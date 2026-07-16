# supabase/

Estructura del backend Supabase. Estas carpetas las llenan `db-architect`
(schema, RLS, tests de aislamiento, seed) y `backend-dev` (Edge Functions)
en sus tareas de `docs/05-tasks.md`.

> Por ahora no usamos Supabase CLI ni Docker local: las migraciones se aplican
> pegándolas **en orden** en el SQL Editor del proyecto. La convención de
> nombres ya es compatible con la CLI si más adelante se incorpora.

## Convención por carpeta

- `migrations/` — Migraciones SQL, una por cambio de schema, nombradas
  `YYYYMMDDHHMMSS_descripcion.sql` (formato Supabase CLI). Se aplican en orden
  y **nunca se editan una vez aplicadas**: los cambios van en una migración
  nueva. Toda tabla de negocio lleva `restaurant_id` + política RLS
  (ver `docs/02-arquitectura.md`).

- `functions/` — Edge Functions (Deno/TypeScript), una carpeta por función
  con su `index.ts`: `open-session/`, `create-payment/`, `mp-webhook/`,
  `notify/`. Secretos SOLO vía secrets de Supabase
  (Dashboard → Edge Functions → Secrets); jamás hardcodeados.

- `tests/` — Tests de la capa de datos: aislamiento multi-tenant sobre RLS
  y validación de políticas por rol. Corren contra la DB usando
  `SUPABASE_DB_URL` / `SUPABASE_SERVICE_ROLE_KEY` de `.env.local`.

- `seed/` — Datos de desarrollo (restaurante demo, 6 mesas, menú de
  parrillada, 1 admin, 2 waiters). Solo para entornos de dev, jamás en
  producción.
