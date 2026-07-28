# 05 — Plan de tareas

> Documento vivo. El orquestador marca `[x]` al completar cada tarea **después** de que
> `qa-reviewer` la apruebe. Anotar al lado decisiones o desvíos relevantes.
> Agente sugerido entre paréntesis.

## Fase 0 — Fundaciones

- [x] Scaffolding del monorepo pnpm: `apps/client`, `apps/staff`, `packages/shared`, `supabase/` (backend-dev)
- [x] Setup Supabase + convención de migraciones (db-architect)
  - Desvío: sin CLI ni Docker local. Migraciones SQL en `supabase/migrations/` aplicadas
    a mano en el SQL Editor (ver `supabase/README.md`), nombradas `YYYYMMDDHHMMSS_*.sql`.
- [x] Schema inicial completo según `02-arquitectura.md` + políticas RLS (db-architect)
  - `20260716120000_extensions_and_helpers.sql`, `20260716120100_schema.sql`, `20260716120200_rls.sql`.
  - `mp_access_token` protegido (SELECT revocado; branding público vía `get_restaurant_by_slug()`,
    función y no vista: una vista se lista entera y expone la cartera de clientes).
- [x] Tests de aislamiento multi-tenant sobre RLS (qa-reviewer define casos, db-architect implementa)
  - `supabase/tests/rls_isolation.sql` (script autoejecutable en SQL Editor, hace ROLLBACK).
- [x] Seed de desarrollo: 1 restaurante demo, 6 mesas, menú de parrillada, 1 admin, 2 waiters (db-architect)
  - `supabase/seed/seed.sql`. Logins demo (password `demo1234`): `admin@demo.test`, `mozo1@demo.test`, `mozo2@demo.test`.
- [x] CI mínimo: typecheck + tests en cada push (backend-dev)
  - `.github/workflows/ci.yml`: pnpm install + `pnpm typecheck` + `pnpm test` (Node 22).

> **Fase 0 verificada end-to-end el 28/07/2026.** Runbook de `supabase/README.md` (pasos 0-6)
> corrido contra el proyecto Supabase real: migraciones, seed y `rls_isolation.sql` completo
> en verde. Antes: 2 rondas de `qa-reviewer` + re-revisión (leaks cross-tenant cerrados vía
> FKs compuestas, pago manual por RPC `register_manual_payment`, archivado en menú, bloque
> espejo A↔B en el test).
>
> **Bug que solo apareció en la corrida real**: `restaurants` tenía policy de UPDATE sin
> policy de SELECT. En Postgres las policies de SELECT aplican también al `WHERE` de un
> UPDATE, así que el update de branding afectaba 0 filas **sin error**. Sobrevivió a las
> dos revisiones estáticas porque grant de columnas y policy son capas distintas y el
> razonamiento las mezcló. Regla incorporada a `docs/06-rls-test-cases.md`:
> *toda tabla con policy de UPDATE o DELETE necesita además policy de SELECT para el mismo rol*.

## Fase 1 — Mesa digital

- [ ] Edge Function `open-session` (validación de token, sesión compartida, JWT de mesa, rate limit) (backend-dev)
  - Requisito (qa-reviewer): esta función es la que emite la señal de tenant suspendido
    (F8 "servicio no disponible"). La superficie pública no distingue suspendido de menú
    vacío a propósito (`get_restaurant_by_slug` no filtra, para que el 404 no delate).
- [ ] Edge Function `notify` + tabla `push_subscriptions` + envío Web Push VAPID (backend-dev)
- [ ] App cliente: ruta `/t/{qr_token}`, pantallas de apertura y error (frontend-dev, skill impeccable)
- [ ] App staff: auth, shell por rol, registro de push, onboarding instalación iOS (frontend-dev)
- [ ] Panel waiter v1: mesas asignadas en vivo (Realtime) (frontend-dev)
- [ ] Dashboard caja v1: grilla de mesas en vivo + sonido (frontend-dev)
- [ ] Generación de QR imprimible por mesa (PNG/PDF) (backend-dev)

## Fase 2 — Pedidos

- [ ] Cliente: menú por categorías, carrito, notas por ítem, confirmación de pedido (frontend-dev)
- [ ] Creación de `orders`/`order_items` con snapshot de precio, vía Edge Function con JWT de mesa (backend-dev)
- [ ] Estados de pedido en vivo para el cliente (frontend-dev)
- [ ] Waiter/caja: ver pedidos por mesa y avanzar estados (frontend-dev)
- [ ] Notificaciones de pedido nuevo (matriz de `03-features.md`) (backend-dev)
- [ ] Admin: ABM de menú (categorías, ítems, disponibilidad, fotos a Storage) (frontend-dev)

## Fase 3 — Cuenta y pago

- [ ] Cliente: "Pedir la cuenta" + detalle consolidado de la sesión (frontend-dev)
- [ ] Edge Function `create-payment`: preferencia Checkout Pro con credenciales del tenant (backend-dev)
- [ ] Edge Function `mp-webhook`: verificación, re-consulta a API MP, idempotencia, cierre de sesión (backend-dev)
- [ ] Pantallas de resultado de pago (éxito / rechazo / pendiente) (frontend-dev)
- [ ] Pago manual (efectivo/POS) desde waiter/caja + cierre manual de sesión (frontend-dev)
  - Va por `supabase.rpc('register_manual_payment', ...)` — `payments` no tiene policy de
    INSERT y el monto lo calcula el server. 409 = "ya cobrada" (retry devuelve el mismo
    payment_id), 403 = sin permiso.
- [ ] Test E2E del ciclo completo con cuenta sandbox de MP (qa-reviewer)

## Fase 4 — Operación SaaS

- [ ] Panel superadmin: alta de restaurante, credenciales MP encriptadas, primer admin, suspender tenant (backend-dev + frontend-dev)
- [ ] Admin: ABM de mesas (crear, desactivar, regenerar QR) y de meseros con asignaciones (frontend-dev)
  - Requisito (qa-reviewer): borrar el perfil de un mesero NO le revoca el acceso (los claims
    viven en `auth.users`, fuera del alcance del admin por PostgREST). El offboarding real
    necesita una Edge Function con `service_role` que banee el usuario o limpie sus claims.
- [ ] Historial y totales del día para admin (frontend-dev)
- [ ] Branding por tenant en app cliente (logo, color) (frontend-dev)
- [ ] Hardening: revisar checklist de seguridad de `02-arquitectura.md` completo (qa-reviewer)
- [ ] Deploy productivo + dominio + docs de operación (backend-dev)

## Backlog futuro (no MVP)

- Propinas y división de cuenta entre comensales
- Cobro automatizado de la suscripción (MP Suscripciones/Preapproval con nuestra cuenta)
- Onboarding self-service de restaurantes
- Integración facturación electrónica (DGI) / POS
- Multi-sucursal real y multi-idioma
- Analytics para el restaurante (ticket promedio, tiempos por mesa, ranking de ítems)
