# 06 — Casos de test de aislamiento multi-tenant (RLS)

> Definidos por `qa-reviewer` en Fase 0. `db-architect` los implementa como suite ejecutable.
> Documento vivo: si el schema agrega tablas, se agregan casos acá primero.

## Decisiones tomadas (orquestador, Fase 0)

- **Menú público (caso 26)**: lectura directa vía políticas RLS específicas para `anon` sobre
  `menu_categories`/`menu_items` (solo filas activas, solo columnas de menú) + vista pública
  mínima del restaurante (`name`, `slug`, branding). No se usa Edge Function para leer menú.
- **Pago manual (caso 16)**: vía función Postgres `SECURITY DEFINER` (RPC) que valida rol/tenant
  del JWT, chequea status de la sesión, inserta el payment (`cash`/`pos`), cierra la sesión y
  registra el evento — atómico. `payments` no tiene política INSERT para roles cliente.
  Implementado como `public.register_manual_payment(session_id, method)`; el monto lo calcula
  `public.session_total()` y nunca viaja como parámetro.
- **`events_log` (caso 18)**: SELECT permitido al `admin` del propio tenant (alimenta el
  historial de F7). Escritura solo server-side (service_role / funciones definer).

## Fixture común (setup con `service_role`, una sola vez por corrida)

- **Restaurante A** y **Restaurante B**, activos, cada uno con `mp_access_token` dummy y 1 branch.
  **Restaurante C suspendido** (`subscription_status = 'suspended'`) con menú, para el control
  negativo del menú público.
- Staff: `adminA`, `adminB`, `waiterA1`, `waiterA2`, `waiterB1` (usuarios Auth reales con
  `restaurant_id` y `role` en `app_metadata`, más su fila en `users_profile`), y **`ghostA`**:
  usuario Auth del tenant A **sin `restaurant_id` ni `role` en `app_metadata`**, para el caso 33.
- Mesas: `A-t1`, `A-t2`, `B-t1` (con `qr_token`).
- `waiter_tables`: waiterA1 → A-t1; waiterB1 → B-t1. **waiterA2 y ghostA sin mesas asignadas.**
- Sesiones abiertas: `sA1` (mesa A-t1), `sA2` (mesa A-t2), `sB1` (mesa B-t1).
- Menú: 1 categoría activa + 2 ítems por restaurante (uno con `is_available = false`). En A,
  además: **1 categoría apagada** (`is_active = false`) con un ítem adentro y **1 ítem archivado**
  (`archived_at not null`) en la categoría activa. Los tres casos se ocultan distinto y por
  motivos distintos.
- 1 order con 2 `order_items` en `sA1` (total 1600); 1 order en `sB1`.
- 1 payment `pending` por restaurante.
- 1 `push_subscription` para waiterA1, waiterA2, ghostA y waiterB1.
- 1 fila de `events_log` por restaurante.

**Identidades**: `service_role`, `adminA`, `adminB`, `waiterA1`, `waiterA2`, `waiterB1`, `ghostA`,
`anon` (anon key sin sesión), y JWT de sesión de mesa (casos 27–29, desde Fase 1). Las de B no son
decorativas: la sección 3 se recorre también **en espejo** (B contra A), porque una policy
asimétrica pasaría inadvertida probando en una sola dirección.

**Convención "denegado"**: error explícito (`42501`) **o** efecto nulo (0 filas). En escrituras,
el test debe **releer con `service_role`** y confirmar que el dato no cambió. El nombre de cada
caso dice **qué capa** deniega (`[policy]`, `[FK]`, `[sin policy]`, `[grant]`, `[RPC]`): varios
casos los frena una FK compuesta o la ausencia de policy, no una policy, y conviene saberlo.

**Convivencia con el seed**: el test corre después de `seed/seed.sql` (paso 4 del README), así que
toda aserción que no pase por RLS —bloque de `anon` y bloque de `service_role`— filtra por los
tenants del fixture. Un conteo global fallaría por las filas del seed avisando de una fuga que no
existe, y un falso positivo acá es peor que no tener el test.

## Sección 1 — Metadatos

1. **[bloqueante] RLS activo en todas las tablas.** `rowsecurity = true` en las 13 tablas
   (`restaurants`, `branches`, `users_profile`, `tables`, `waiter_tables`, `table_sessions`,
   `menu_categories`, `menu_items`, `orders`, `order_items`, `payments`, `push_subscriptions`,
   `events_log`). Fallar si aparece una tabla nueva en `public` sin RLS (lista blanca, no fija).
2. **[importante] Sin políticas universales permisivas.** Ninguna política `USING (true)` para
   `anon`/`authenticated` sobre tablas de negocio, salvo la excepción documentada del menú público.

## Sección 2 — Controles positivos

3. **[importante] adminA ve lo suyo.** SELECT de adminA sobre cada tabla con datos de A devuelve
   > 0 filas. Sin esto, los tests negativos no prueban nada.
4. **[importante] `service_role` bypassea RLS.** Ve datos de A y B (sanidad del fixture).

## Sección 3 — Cross-tenant por tabla (identidad: adminA)

5. **[bloqueante] `restaurants`.** SELECT sin filtro → **exactamente 1 fila**: la del propio
   tenant. Cualquier staff (admin o waiter) lee las 5 columnas de branding de su restaurante
   (`restaurants_staff_select`, scopeada por `app.current_restaurant_id()`); la fila de B no es
   visible ni con el id en la mano. UPDATE/DELETE de B sin efecto; INSERT denegado (alta solo
   superadmin vía service_role). Control positivo: el admin **sí** puede actualizar
   `logo_url`/`primary_color` de su propio restaurante. Ese UPDATE depende de **las dos capas
   juntas**: el `grant select` a nivel columna (Postgres exige el privilegio para el `WHERE`) y
   la policy de SELECT (las policies de SELECT se aplican a toda lectura que haga un UPDATE,
   `WHERE` incluido, no solo al `RETURNING`). Con el grant pero sin policy, el UPDATE afecta
   **0 filas sin error** — falla silenciosa, verificada contra un Supabase real.
   Regla general para el resto de las tablas: toda tabla con policy de UPDATE o DELETE necesita
   además una policy de SELECT que cubra al mismo rol.
6. **[bloqueante] Credenciales MP nunca legibles desde el cliente.** adminA, waiterA1 y anon no
   pueden leer `mp_access_token`/`mp_public_key`/`subscription_status` **ni del propio
   restaurante**, aunque la fila sí sea visible por la policy del caso 5. Lo que lo impide es el
   `grant` de columnas, una capa antes que RLS: da 42501, no 0 filas. `select=*` de PostgREST
   tampoco las devuelve (muere con el mismo 42501). El guardarraíl de metadatos se asserta sobre
   `has_column_privilege`, no sobre la ausencia de policies.
7. **[bloqueante] `branches`.** Solo ve branch de A; INSERT con `restaurant_id = B`,
   UPDATE/DELETE de B denegados.
8. **[bloqueante] `users_profile`.** Solo perfiles de A; INSERT cross, UPDATE de adminB,
   DELETE de waiterB1 denegados.
9. **[bloqueante] `tables`.** Solo mesas de A (no lee `qr_token` de B-t1); UPDATE/INSERT/DELETE
   cross denegados.
10. **[bloqueante] `waiter_tables`** (aislamiento vía join). Solo asignaciones de A;
    INSERT `(waiterA1, B-t1)`, INSERT `(waiterB1, A-t1)` y DELETE cross denegados. Ambas patas
    de la FK deben ser del tenant del que escribe.
11. **[bloqueante] `table_sessions`.** Solo sesiones de A; UPDATE de `sB1` (cerrarla/`paid`),
    INSERT con `restaurant_id = B`, DELETE de `sB1` denegados.
12. **[bloqueante] `menu_categories`.** Solo lo de A; escrituras cross denegadas.
13. **[bloqueante] `menu_items`.** Ídem 12, incluyendo UPDATE del `price` de un ítem de B.
14. **[bloqueante] `orders`.** Solo orders de A; UPDATE de status de la order de `sB1`,
    INSERT apuntando a `sB1`, DELETE denegados.
15. **[bloqueante] `order_items`** (aislamiento vía join con `orders`). 0 filas de B visibles
    (incluso filtrando por `order_id` de B conocido); INSERT/UPDATE cross denegados.
    Sub-caso: INSERT en order propia de A con `menu_item_id` de B → denegado (política o constraint).
16. **[bloqueante] `payments`.** Solo payments de A. **Ningún** INSERT/UPDATE/DELETE directo desde
    roles cliente: la tabla no tiene políticas de escritura (registro inmutable; las únicas altas
    son `mp-webhook` con service_role y la RPC definer). El pago manual se prueba vía
    `register_manual_payment`: falla con sesión de otro tenant, con sesión inexistente, con
    `method='mp'`, y para un waiter sin esa mesa asignada. Camino feliz (waiter dueño de la mesa):
    el monto sale de `session_total()`, la sesión queda `closed` y se registran los eventos.
    **Retry idempotente**: llamarla dos veces devuelve el mismo `payment_id` y no crea un segundo
    pago (invariante clavada además por `uq_one_approved_payment_per_session`).
17. **[bloqueante] `push_subscriptions`** (keyed por `user_id` **y** tenant). waiterA1 solo ve/toca
    las suyas; INSERT/UPDATE/DELETE sobre suscripciones de waiterB1 **y de waiterA2** (mismo
    tenant) denegados. Aislamiento por usuario, no solo por tenant.
18. **[bloqueante] `events_log` inmutable.** SELECT: **solo el admin** del propio tenant (decisión:
    la auditoría junta los pagos de todo el local, el waiter no la lee → waiterA1 y waiterB1 ven
    0 filas). Toda escritura desde roles cliente denegada.

## Sección 4 — Rol waiter

19. **[importante] Waiter limitado a sus mesas asignadas (lectura).** waiterA1 (solo A-t1) ve
    `sA1` y su order; **no ve `sA2`** (mismo tenant, mesa no asignada). Por RLS, no por filtro de app.
20. **[importante] Waiter no opera mesas no asignadas.** waiterA2 no puede UPDATE order/status de
    `sA1`; waiterA1 sí (`sent → preparing`, cierre manual).
21. **[importante] Waiter no se autoasigna mesas.** INSERT/DELETE en `waiter_tables` por waiters
    denegado (ABM del admin, F7).
22. **[importante] Waiter no hace ABM.** INSERT/UPDATE/DELETE en `menu_items`, `menu_categories`,
    `tables`, `branches`, `users_profile` denegado. Lectura del menú y de las sucursales propias
    permitida. Ojo con `branches`: es la tabla donde es más fácil que se cuele una policy `for all`
    sin `is_admin()`, y por el `on delete set null` de `tables → branches` un DELETE ahí deja todas
    las mesas del local sin sucursal.
23. **[bloqueante] Waiter cross-tenant.** waiterA1 sobre datos de B: 0 filas / denegado.
    Y en espejo: waiterB1 sobre datos de A.

## Sección 5 — Anon y JWT de sesión de mesa

24. **[bloqueante] Anon no lee nada** salvo la excepción del menú público (caso 26). Incluye
    `tables` (`qr_token`), `restaurants`, `table_sessions`, `payments`.
25. **[bloqueante] Anon no escribe nada.** INSERT en `table_sessions`, `orders`, `order_items`,
    `payments`, `push_subscriptions`; UPDATE/DELETE spot: todo denegado.
26. **[bloqueante] Lectura pública del menú (decisión tomada: políticas RLS específicas).**
    anon puede SELECT `menu_categories`/`menu_items` de tenants activos, y el branding por
    `get_restaurant_by_slug(slug)` — función, no vista: de a un restaurante, sin poder listarlos
    todos, y devolviendo solo `id, name, slug, logo_url, primary_color`. Esa vía NO expone
    `restaurants.mp_*`, `subscription_status`, `tables.qr_token` ni ninguna otra tabla.
    Se ocultan por motivos distintos y hay que probar los tres: categoría apagada
    (`is_active = false`) → ni ella ni sus ítems; ítem archivado (`archived_at`) → no aparece;
    tenant suspendido → no aparece nada. Y el control opuesto: el ítem **agotado**
    (`is_available = false`) **sí** se muestra (F2), marcado como tal.
27. **[bloqueante] JWT de sesión de mesa no abre PostgREST.** *(Skipeado hasta Fase 1.)*
    Bearer de mesa directo contra la API de datos se comporta como anon.
28. **[bloqueante] JWT de mesa no cruza sesiones ni tenants.** *(Skipeado hasta Fase 1/2.)*
    Las Edge Functions usan los claims del JWT, no el body.
29. **[importante] JWT de sesión cerrada/expirada.** *(Skipeado hasta Fase 1.)* Sesión cerrada →
    operación denegada (chequeo de `status` server-side).

## Sección 6 — Escalación de privilegios

30. **[bloqueante] `restaurant_id` y `role` inmutables en el propio perfil.** adminA no puede
    setearse `restaurant_id = B`; waiterA1 no puede setearse `role = 'admin'`. Verificar releyendo
    con service_role. Ninguna vía cliente puede tocar `app_metadata`.
31. **[bloqueante] WITH CHECK en INSERT.** No se insertan filas con `restaurant_id` ajeno
    (sistemático, todas las tablas).
32. **[bloqueante] WITH CHECK en UPDATE.** No se "mueven" filas propias a otro tenant
    (`UPDATE ... SET restaurant_id = B` denegado).
33. **[importante] Fail-closed sin claims.** Usuario Auth sin `restaurant_id`/`role` en
    `app_metadata` → 0 filas en todas las tablas de negocio. Claim ausente ≠ comodín.

## Sección 7 — Realtime

34. **[importante] Realtime respeta RLS.** adminA suscripto a `postgres_changes` recibe solo
    eventos de A; waiterA1 recibe eventos de A-t1 pero no de A-t2. Si es impráctico en CI,
    queda documentado como verificación manual obligatoria antes de cerrar Fase 1.

## Notas de implementación

- Casos 27–29: escritos y skipeados hasta que exista `open-session` (Fase 1).
- Suite parametrizable por tabla para la sección 3 (no duplicar código).
- Cada test negativo de escritura relee con service_role para confirmar no-efecto.
- Skipear la suite completa con mensaje claro si faltan `SUPABASE_URL` / keys / `SUPABASE_DB_URL`.
- Fixture idempotente: IDs deterministas o limpieza al inicio.
