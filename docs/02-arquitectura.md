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
- El **cliente comensal no tiene usuario**: opera con un token de sesión de mesa (ver abajo) contra Edge Functions o vistas públicas muy limitadas. Nunca con el anon key directo a tablas de negocio sin política específica.
- `service_role` **solo** dentro de Edge Functions. Jamás en el frontend.

## Modelo de datos (tablas core)

```
restaurants        id, name, slug, mp_access_token (encriptado), mp_public_key,
                   subscription_status, created_at
branches           id, restaurant_id, name, address        -- v1 puede tener 1 sola por restaurante
users_profile      id (= auth.users.id), restaurant_id, role (admin|waiter), display_name
tables             id, restaurant_id, branch_id, number, qr_token (uuid, regenerable), is_active
waiter_tables      waiter_id, table_id                     -- asignación mesero ↔ mesa
table_sessions     id, restaurant_id, table_id, status, opened_at, closed_at
                   -- status: open | ordering | bill_requested | paid | closed
menu_categories    id, restaurant_id, name, sort_order, is_active
menu_items         id, restaurant_id, category_id, name, description, price, image_url, is_available
orders             id, restaurant_id, table_session_id, status, created_at
                   -- status: sent | preparing | delivered | cancelled
order_items        id, order_id, menu_item_id, qty, unit_price (snapshot), notes
payments           id, restaurant_id, table_session_id, mp_payment_id, amount,
                   status (pending|approved|rejected), method (mp|cash|pos), created_at
push_subscriptions id, user_id, endpoint, keys_p256dh, keys_auth, created_at
events_log         id, restaurant_id, table_session_id, type, payload, created_at  -- auditoría
```

Reglas:
- Precios se **snapshotean** en `order_items.unit_price` (cambiar el menú no altera pedidos pasados).
- `qr_token` es regenerable por el admin (si un QR se filtra o se imprime de nuevo).
- Todas las tablas: índice por `restaurant_id`; FKs con `on delete restrict` salvo justificación.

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

- **Pantallas abiertas** (dashboard de caja, panel de mesero activo, vista del cliente): Supabase Realtime sobre `table_sessions` y `orders` filtrado por `restaurant_id` (y mesas asignadas para waiter).
- **Celular del mesero con la app en segundo plano**: Web Push (VAPID) enviado desde Edge Function `notify` en cada evento relevante (mesa abierta, pedido nuevo, cuenta pedida).
- iOS: el Push API solo funciona con la PWA **instalada en la pantalla de inicio** (soportado desde iOS 16.4). El panel staff debe detectar iOS-no-instalado y mostrar instrucciones de instalación. En Android funciona sin instalar.
- Sonido + badge en el dashboard de caja ante cada evento.

## Pagos con Mercado Pago

- **Checkout Pro** (redirect/modal) con la cuenta MP **del restaurante**: al pedir el pago, la Edge Function `create-payment` crea una preferencia usando el `mp_access_token` del tenant, con `external_reference = table_session_id` y `notification_url` apuntando a nuestra Edge Function `mp-webhook`.
- `mp-webhook` recibe la notificación, consulta el pago contra la API de MP (nunca confiar solo en el webhook), y si está `approved`: inserta en `payments`, marca la sesión como `paid` → `closed`, emite Realtime + push.
- Idempotencia: `mp_payment_id` único; reintentos del webhook no duplican.
- Pago en efectivo/POS: el mesero o caja marca "pago manual" → mismo cierre de sesión, `payments.method = cash|pos`.
- Credenciales MP por tenant: guardadas encriptadas (Supabase Vault o cifrado app-level con clave en secrets). El frontend jamás las ve; solo usa el `preference_id`/init_point que devuelve la Edge Function.

## Seguridad — checklist permanente

- [ ] RLS activo en TODAS las tablas, incluida `events_log`
- [ ] Tests automatizados de aislamiento entre tenants (usuario del restaurante A no ve datos del B)
- [ ] JWT de sesión de mesa: firmado, con expiración, validado server-side en cada operación
- [ ] Webhook MP: validar origen/firma según doc vigente de MP y re-consultar el pago por API
- [ ] Ningún secreto en el bundle del frontend
- [ ] CORS de Edge Functions restringido a los dominios de las apps
