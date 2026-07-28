# 02 — Arquitectura

## Stack

| Capa | Tecnología | Notas |
|---|---|---|
| Frontend | React + Vite + TypeScript, Tailwind | Dos PWAs separadas (ver `04-frontend.md`) |
| Estado/data | TanStack Query + cliente Supabase | Suscripciones Realtime para todo lo vivo |
| Backend | Supabase (Postgres + Auth + Realtime + Storage) | Single project, single DB |
| Lógica server | Supabase Edge Functions (Deno/TS) | Webhooks MP, envío de push, creación de preferencias de pago |
| Pagos | Mercado Pago Checkout Pro | Credenciales por tenant, sin split |
| Notificaciones | Web Push (VAPID) + Supabase Realtime | Push para meseros, Realtime para pantallas abiertas |
| Repo | Monorepo pnpm workspaces | `apps/client`, `apps/staff`, `packages/shared`, `supabase/` |

## Multi-tenancy

- **Modelo**: base única compartida, columna `restaurant_id` en toda tabla de negocio + **RLS de Postgres**.
- Los usuarios staff (Auth de Supabase) llevan `restaurant_id` y `role` en `app_metadata` (JWT).
- Políticas RLS: un usuario solo lee/escribe filas de su `restaurant_id`. El rol `waiter` además restringido a sus mesas asignadas donde aplique.
- El **cliente comensal no tiene usuario**: opera con un token de sesión de mesa (ver abajo) contra Edge Functions. Lo único que lee directo con el anon key es el menú público (políticas RLS específicas sobre `menu_categories`/`menu_items`, solo lo activo de tenants activos) y el branding, que sale por `public.get_restaurant_by_slug(slug)` — función, no vista: una vista se lista entera y eso expone la cartera de clientes de la plataforma.
- `service_role` **solo** dentro de Edge Functions. Jamás en el frontend.

## Modelo de datos (tablas core)

```
restaurants        id, name, slug, mp_access_token (encriptado), mp_public_key,
                   subscription_status, created_at
branches           id, restaurant_id, name, address        -- v1 puede tener 1 sola por restaurante
users_profile      id (= auth.users.id), restaurant_id, role (admin|waiter), display_name
tables             id, restaurant_id, branch_id, number, qr_token (uuid, regenerable), is_active
waiter_tables      restaurant_id, waiter_id, table_id      -- asignación mesero ↔ mesa
table_sessions     id, restaurant_id, table_id, status, opened_at, closed_at
                   -- status: open | ordering | bill_requested | paid | closed
menu_categories    id, restaurant_id, name, sort_order, is_active
menu_items         id, restaurant_id, category_id, name, description, price, image_url,
                   is_available, archived_at   -- agotado (se muestra) vs. archivado (se oculta)
orders             id, restaurant_id, table_session_id, status, created_at
                   -- status: sent | preparing | delivered | cancelled
order_items        id, order_id, menu_item_id, qty, unit_price (snapshot),
                   item_name (snapshot), notes
payments           id, restaurant_id, table_session_id, mp_payment_id, amount,
                   status (pending|approved|rejected), method (mp|cash|pos), created_at
push_subscriptions id, restaurant_id, user_id, endpoint, keys_p256dh, keys_auth, created_at
events_log         id, restaurant_id, table_session_id, type, payload, created_at  -- auditoría
```

Reglas:
- El pedido **snapshotea precio y nombre** (`order_items.unit_price` e `item_name`): cambiar el menú
  no altera pedidos pasados. Sin `item_name`, renombrar un plato reescribiría retroactivamente todos
  los tickets históricos. `menu_item_id` queda para trazar contra el menú actual.
- El ABM de menú **archiva, no borra**: `menu_items.archived_at` (null = activo) y ninguna política
  de DELETE sobre la tabla. Es reversible y además evita que un borrado dispare el chequeo de la FK
  `restrict` de `order_items` sobre la tabla más grande del modelo. `menu_categories.is_active =
  false` es el equivalente para categorías (mismo concepto, nombre distinto por ahora).
- `qr_token` es regenerable por el admin (si un QR se filtra o se imprime de nuevo).
- Todas las tablas: `restaurant_id` indexado. Alcanza con que sea **prefijo** de un índice
  compuesto (ej. `(restaurant_id, created_at desc)`): no hay que agregar además el índice suelto,
  que solo suma costo de escritura.
- FKs con `on delete restrict` salvo justificación.
- **FKs intra-tenant compuestas**: toda referencia entre tablas del mismo tenant incluye
  `restaurant_id` y apunta contra un `unique (restaurant_id, id)` del padre
  (ej. `table_sessions (restaurant_id, table_id) → tables (restaurant_id, id)`). Una policy RLS
  que solo valide `restaurant_id = mi tenant` deja pasar filas propias con la FK apuntando a otro
  restaurante; con la FK compuesta eso es imposible de representar y las policies no tienen que
  acordarse de chequearlo. `order_items` es la excepción: no lleva `restaurant_id` (es la tabla
  más grande del modelo) y se aísla por join con `orders`; no tiene ninguna policy de escritura.
  **Contrapartida obligatoria**: la Edge Function que crea pedidos corre con `service_role` (sin
  RLS y sin FK compuesta que la frene), así que **tiene que validar que cada `menu_item_id` sea
  del `restaurant_id` de la sesión** antes de insertar. Sin eso queda abierto el sub-caso 15 de
  `06-rls-test-cases.md`.
  Requiere **Postgres ≥ 15**: dos de estas FKs son `on delete set null` y necesitan la sintaxis con
  lista de columnas (`on delete set null (branch_id)`), que llegó en 15. Sin ella, el SET NULL
  anularía también `restaurant_id`, que es NOT NULL.
- **Nada de borrado duro donde hay historia**: `menu_items`, `menu_categories`, `table_sessions`,
  `payments`, `orders` y `events_log` no tienen política de DELETE para roles cliente. Se archiva
  (`archived_at`, `is_active`) o se cambia de estado. Los totales del día y el historial de F7
  cuelgan de esas filas.

## Flujo de sesión de mesa (crítico)

1. QR/NFC de la mesa apunta a `https://app.dominio.com/t/{qr_token}`.
2. La app cliente llama a la Edge Function `open-session` con el `qr_token`.
3. La función valida el token, y:
   - si la mesa ya tiene sesión abierta → devuelve esa sesión (los comensales de la misma mesa comparten sesión);
   - si no → crea `table_session` con status `open` y emite evento Realtime + push al mesero asignado y a caja.
4. La función devuelve un **JWT firmado de sesión de mesa** (claims: `session_id`, `restaurant_id`, `table_id`, expiración ~4h). El cliente lo guarda y lo manda en cada request posterior (pedidos, cuenta, pago).
5. Cerrada la sesión (pago confirmado o cierre manual), el JWT deja de ser válido (chequeo de status en cada operación).

Anti-abuso mínimo v1: rate limit por IP en `open-session` y opción del staff de cerrar/invalidar sesiones dudosas (alguien podría escanear la foto de un QR desde afuera; el mesero confirma presencia al acercarse).

## Tiempo real y notificaciones

- **Pantallas de staff abiertas** (dashboard de caja, panel de mesero activo): Supabase Realtime sobre `table_sessions` y `orders` filtrado por `restaurant_id` (y mesas asignadas para waiter).
- **App del comensal**: **polling** con TanStack Query (~8s), no Realtime. Es una decisión fija, no una degradación: el porqué está en "Escalabilidad → Decisiones tomadas".
- **Celular del mesero con la app en segundo plano**: Web Push (VAPID) enviado desde Edge Function `notify` en cada evento relevante (mesa abierta, pedido nuevo, cuenta pedida). Este es el camino que sostiene el objetivo de <5s de `01-objetivos.md`, no Realtime.
- iOS: el Push API solo funciona con la PWA **instalada en la pantalla de inicio** (soportado desde iOS 16.4). El panel staff debe detectar iOS-no-instalado y mostrar instrucciones de instalación. En Android funciona sin instalar.
- Sonido + badge en el dashboard de caja ante cada evento.

## Pagos con Mercado Pago

- **Checkout Pro** (redirect/modal) con la cuenta MP **del restaurante**: al pedir el pago, la Edge Function `create-payment` crea una preferencia usando el `mp_access_token` del tenant, con `external_reference = table_session_id` y `notification_url` apuntando a nuestra Edge Function `mp-webhook`.
- `mp-webhook` recibe la notificación, consulta el pago contra la API de MP (nunca confiar solo en el webhook), y si está `approved`: inserta en `payments`, marca la sesión como `paid` → `closed`, emite Realtime + push.
  **Contrato con la DB (obligatorio, `backend-dev`)**: el insert del payment y el cierre de la sesión van en **una sola transacción**. Si el pago queda aprobado y la sesión abierta, aunque sea por un instante, el mozo puede cobrarla otra vez en efectivo. El índice `uq_one_approved_payment_per_session` es la última barrera (un segundo pago aprobado da 23505), pero la transacción es lo que evita llegar ahí.
- Idempotencia: `mp_payment_id` único; reintentos del webhook no duplican.
- Pago en efectivo/POS: el mesero o caja marca "pago manual" → mismo cierre de sesión, `payments.method = cash|pos`. Va por la RPC `public.register_manual_payment(session_id, method)` (`SECURITY DEFINER`), **no** por INSERT directo: valida tenant y mesa asignada contra el JWT, **calcula el monto con `public.session_total()`** (el cliente nunca manda `amount`), inserta el pago aprobado, cierra la sesión y registra la auditoría, todo en una transacción. `payments` no tiene ninguna política de escritura para roles cliente: las únicas altas son esa RPC y `mp-webhook` con `service_role`.
- **Un solo total, una sola función**: `public.session_total(session_id)` (suma de `qty × unit_price` de los pedidos **no cancelados**) es la definición única de cuánto se debe. La usan la RPC de pago manual, la cuenta que ve el comensal y la preferencia de MP. Si cada uno la recalculara por su lado, el día que cambie la regla (propina, descuento, servicio) el monto mostrado y el cobrado se separarían.
- Reintentos del pago manual: la RPC es **idempotente**. Si la sesión ya tiene un pago aprobado, devuelve ese `payment_id` en vez de cobrar de nuevo (el doble tap del mozo o un reintento por wifi cortado no duplican nada).
- Credenciales MP por tenant: guardadas encriptadas (Supabase Vault o cifrado app-level con clave en secrets). El frontend jamás las ve; solo usa el `preference_id`/init_point que devuelve la Edge Function.

## Escalabilidad

> Esta sección existe para contestar de una vez "¿tengo que cambiar algo si crezco?".
> Mientras las métricas de abajo estén por debajo de su umbral, la respuesta es **no**.

**La cantidad de restaurantes NO es una métrica de escalado.** Es el error de intuición más
común acá. Un local de 60 mesas con 4 turnos pesa lo que 15 locales chicos. Lo que escala es
**sesiones por día** y **conexiones concurrentes en pico**. Llegar a 200 tenants no dispara nada
por sí solo.

Calibración de referencia: 200 restaurantes ≈ 12.000 sesiones/día ≈ 11M `orders`, 44M
`order_items` y 26M `events_log` por año. Postgres maneja ese volumen sin despeinarse; lo único
que crece sin techo es el storage de `events_log`.

### Decisiones tomadas (fijas, no dependen del volumen)

**Comensal → polling. Staff → Realtime + Web Push.**

No es un umbral ni un plan B: es el diseño desde el día uno. Cada superficie va al mecanismo que
le corresponde por sus condiciones reales, no por su latencia ideal.

- El comensal está en el peor entorno posible: wifi de restaurante saturado, celular en el
  bolsillo, pestaña que el navegador suspende. Ahí el WebSocket se cae seguido y cada reconexión
  obliga a reconciliar los eventos perdidos — fuente conocida de bugs. Polling con
  `refetchOnWindowFocus` da datos frescos justo en el instante en que el usuario vuelve a mirar
  la pantalla, que es el único momento que importa, y sin estado que reconciliar.
- El comensal tolera 8–10s para enterarse de que su pedido pasó a "en preparación".
- El staff está en el entorno opuesto: wifi del local, PWA instalada, pantalla encendida, ~5
  dispositivos por restaurante. Ahí la latencia sí es plata y Realtime se justifica.
- Efecto de escala: el comensal era ~80% de las conexiones. Con esta división, 200 restaurantes
  son ~1.000 conexiones concurrentes en vez de ~3.000.

Regla que resume el criterio: **el entorno menos estable se lleva el mecanismo más estable.**

> Implicancia para `frontend-dev`: `apps/client` arranca con polling. No hay que dejar Realtime
> "preparado por si acaso" ni abstraer el mecanismo detrás de una capa de cambio.

**Multi-tenancy pooled, no silo.** Descartados explícitamente: Kubernetes, DB por tenant,
instancia por tenant. El modelo de negocio es suscripción fija mensual, así que costo marginal
por tenant cercano a cero no es una optimización: es un requisito. Silo implicaría provisioning
por cliente y N estados de migración distintos. Se reconsidera solo si un tenant exige
aislamiento físico por contrato — y en ese caso la respuesta es un proyecto Supabase dedicado
para ese cliente, no migrar la plataforma.

### Umbrales

Ordenados por cuándo pegan. Ninguno se toca antes de que su métrica lo pida.

| Disparador | Métrica | Umbral | Acción |
|---|---|---|---|
| Retención de `events_log` | `pg_total_relation_size('public.events_log')` | 5 GB | Job `pg_cron` que borra eventos de más de 90 días |
| Conexiones Realtime del staff | Pico concurrente (Supabase → Reports → Realtime) | 60% del límite del plan | Subir de tier |
| Particionado de pedidos | Filas en `order_items` | ~50M | Particionar por rango mensual sobre `created_at` |

Detalles:

- **Retención**: se borra todo salvo `type = 'payment_approved'`, que se conserva
  indefinidamente — son registros de movimientos de plata, pesan poco (un evento por sesión
  contra ~6 del resto) y borrarlos se lamenta después. El índice
  `idx_events_log_restaurant_created` es el que hace viable el `DELETE` por fecha.
- **Particionado**: el más caro de los tres y probablemente nunca haga falta. No adelantarlo.

## Seguridad — checklist permanente

- [ ] RLS activo en TODAS las tablas, incluida `events_log`
- [ ] Tests automatizados de aislamiento entre tenants (usuario del restaurante A no ve datos del B)
- [ ] JWT de sesión de mesa: firmado, con expiración, validado server-side en cada operación
- [ ] Webhook MP: validar origen/firma según doc vigente de MP y re-consultar el pago por API
- [ ] Ningún secreto en el bundle del frontend
- [ ] CORS de Edge Functions restringido a los dominios de las apps
