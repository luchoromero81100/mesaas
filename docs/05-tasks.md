# 05 — Plan de tareas

> Documento vivo. El orquestador marca `[x]` al completar cada tarea **después** de que
> `qa-reviewer` la apruebe. Anotar al lado decisiones o desvíos relevantes.
> Agente sugerido entre paréntesis.

## Fase 0 — Fundaciones

- [ ] Scaffolding del monorepo pnpm: `apps/client`, `apps/staff`, `packages/shared`, `supabase/` (backend-dev)
- [ ] Setup Supabase local (CLI) + proyecto remoto; convención de migraciones (db-architect)
- [ ] Schema inicial completo según `02-arquitectura.md` + políticas RLS (db-architect)
- [ ] Tests de aislamiento multi-tenant sobre RLS (qa-reviewer define casos, db-architect implementa)
- [ ] Seed de desarrollo: 1 restaurante demo, 6 mesas, menú de parrillada, 1 admin, 2 waiters (db-architect)
- [ ] CI mínimo: typecheck + tests en cada push (backend-dev)

## Fase 1 — Mesa digital

- [ ] Edge Function `open-session` (validación de token, sesión compartida, JWT de mesa, rate limit) (backend-dev)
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
- [ ] Test E2E del ciclo completo con cuenta sandbox de MP (qa-reviewer)

## Fase 4 — Operación SaaS

- [ ] Panel superadmin: alta de restaurante, credenciales MP encriptadas, primer admin, suspender tenant (backend-dev + frontend-dev)
- [ ] Admin: ABM de mesas (crear, desactivar, regenerar QR) y de meseros con asignaciones (frontend-dev)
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
