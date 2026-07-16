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
- **`events_log` (caso 18)**: SELECT permitido al `admin` del propio tenant (alimenta el
  historial de F7). Escritura solo server-side (service_role / funciones definer).

## Fixture común (setup con `service_role`, una sola vez por corrida)

- **Restaurante A** y **Restaurante B**, cada uno con `mp_access_token` dummy y 1 branch.
- Staff: `adminA`, `adminB`, `waiterA1`, `waiterA2`, `waiterB1` (usuarios Auth reales con
  `restaurant_id` y `role` en `app_metadata`, más su fila en `users_profile`).
- Mesas: `A-t1`, `A-t2`, `B-t1` (con `qr_token`).
- `waiter_tables`: waiterA1 → A-t1; waiterB1 → B-t1. **waiterA2 sin mesas asignadas.**
- Sesiones abiertas: `sA1` (mesa A-t1), `sA2` (mesa A-t2), `sB1` (mesa B-t1).
- Menú: 1 categoría + 2 ítems por restaurante (uno con `is_available = false`).
- 1 order con 2 `order_items` en `sA1`; 1 order en `sB1`.
- 1 payment por restaurante.
- 1 `push_subscription` para waiterA1, waiterA2 y waiterB1.
- 1 fila de `events_log` por restaurante.

**Identidades**: `service_role`, `adminA`, `adminB`, `waiterA1`, `waiterA2`, `anon`
(anon key sin sesión), y JWT de sesión de mesa (casos 27–29, desde Fase 1).

**Convención "denegado"**: error explícito (`42501`) **o** efecto nulo (0 filas). En escrituras,
el test debe **releer con `service_role`** y confirmar que el dato no cambió.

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

5. **[bloqueante] `restaurants`.** SELECT sin filtro → solo fila A; UPDATE/DELETE de B sin efecto;
   INSERT denegado (alta solo superadmin vía service_role).
6. **[bloqueante] Credenciales MP nunca legibles desde el cliente.** adminA, waiterA1 y anon no
   pueden leer `mp_access_token`/`mp_public_key` **ni del propio restaurante**. `select=*` de
   PostgREST tampoco las devuelve.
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
16. **[bloqueante] `payments`.** Solo payments de A; INSERT cross, UPDATE (`status='approved'`),
    DELETE denegados. Dentro del propio tenant: INSERT con `method='mp'` o `status='approved'`
    desde cliente denegado (solo `mp-webhook` con service_role); UPDATE/DELETE de payments
    existentes denegado (registro inmutable). Pago manual: solo vía RPC definer (ver decisiones).
17. **[bloqueante] `push_subscriptions`** (keyed por `user_id`). waiterA1 solo ve/toca las suyas;
    INSERT/UPDATE/DELETE sobre suscripciones de waiterB1 **y de waiterA2** (mismo tenant)
    denegados. Aislamiento por usuario, no solo por tenant.
18. **[bloqueante] `events_log` inmutable.** SELECT: admin ve solo eventos de A (decisión: admin
    del tenant puede leer); waiter según spec. Toda escritura desde roles cliente denegada.

## Sección 4 — Rol waiter

19. **[importante] Waiter limitado a sus mesas asignadas (lectura).** waiterA1 (solo A-t1) ve
    `sA1` y su order; **no ve `sA2`** (mismo tenant, mesa no asignada). Por RLS, no por filtro de app.
20. **[importante] Waiter no opera mesas no asignadas.** waiterA2 no puede UPDATE order/status de
    `sA1`; waiterA1 sí (`sent → preparing`, cierre manual).
21. **[importante] Waiter no se autoasigna mesas.** INSERT/DELETE en `waiter_tables` por waiters
    denegado (ABM del admin, F7).
22. **[importante] Waiter no hace ABM.** INSERT/UPDATE en `menu_items`, `menu_categories`,
    `tables`, `branches`, `users_profile` denegado. Lectura del menú propio permitida.
23. **[bloqueante] Waiter cross-tenant.** waiterA1 sobre datos de B: 0 filas / denegado.

## Sección 5 — Anon y JWT de sesión de mesa

24. **[bloqueante] Anon no lee nada** salvo la excepción del menú público (caso 26). Incluye
    `tables` (`qr_token`), `restaurants`, `table_sessions`, `payments`.
25. **[bloqueante] Anon no escribe nada.** INSERT en `table_sessions`, `orders`, `order_items`,
    `payments`, `push_subscriptions`; UPDATE/DELETE spot: todo denegado.
26. **[bloqueante] Lectura pública del menú (decisión tomada: políticas RLS específicas).**
    anon puede SELECT `menu_categories`/`menu_items` activos (solo columnas de menú) y la vista
    pública del restaurante (`name`, `slug`, branding). Esa vía NO expone `restaurants.mp_*`,
    `tables.qr_token` ni ninguna otra tabla.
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
