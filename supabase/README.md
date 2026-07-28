# supabase/

Estructura del backend Supabase. Estas carpetas las llenan `db-architect`
(schema, RLS, tests de aislamiento, seed) y `backend-dev` (Edge Functions)
en sus tareas de `docs/05-tasks.md`.

> Por ahora no usamos Supabase CLI ni Docker local: las migraciones se aplican
> pegándolas **en orden** en el SQL Editor del proyecto. La convención de
> nombres ya es compatible con la CLI si más adelante se incorpora.

## Puesta en marcha desde cero

Todo se pega en el **SQL Editor** del proyecto (Dashboard → SQL Editor → New query).
Corré cada paso completo y confirmá que terminó sin error antes de pasar al siguiente.

**Paso 0 — Reset (solo si reusás un proyecto que ya tenía el schema).**
Pegá `reset.sql`. Es destructivo: borra todas las tablas, datos y usuarios de prueba.
La query de verificación al final tiene que devolver **0, 0, 0**.
Si tu proyecto Supabase es nuevo y está vacío, saltealo.

**Paso 1 — Credenciales.**
Copiá `.env.example` a `.env.local` en la raíz del repo y completá desde
Dashboard → Settings → API: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`,
`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`. La `SUPABASE_DB_URL` sale de
Settings → Database → Connection string.

**Paso 2 — Migraciones, en este orden exacto.**
El orden importa: la segunda crea tablas que la tercera referencia.

1. `migrations/20260716120000_extensions_and_helpers.sql`
2. `migrations/20260716120100_schema.sql`
3. `migrations/20260716120200_rls.sql`

> Requiere **Postgres 15 o superior** (`select version();`). El schema usa
> `on delete set null (columna)` en dos FKs compuestas, sintaxis que llegó en 15.
> Cualquier proyecto Supabase creado de 2023 en adelante ya viene con 15+.

**Paso 3 — Verificar que RLS quedó activo en todas las tablas.**
Esta query tiene que devolver **cero filas**. Si devuelve alguna, esa tabla está
expuesta y no se sigue hasta arreglarla:

```sql
select tablename from pg_tables
where schemaname = 'public' and rowsecurity = false;
```

**Paso 4 — Seed de desarrollo (nunca en producción).**
Pegá `seed/seed.sql`. Deja un restaurante demo con mesas, menú, 1 admin y 2 waiters.
Usuarios: `admin@demo.test` / `mozo1@demo.test` / `mozo2@demo.test`, password `demo1234`.

**Paso 5 — Test de aislamiento multi-tenant.**
Pegá `tests/rls_isolation.sql`. **Todas las aserciones tienen que pasar.** Es la
única verificación de que un restaurante no ve los datos de otro; si falla una,
hay una fuga de datos entre tenants y no se avanza a las Edge Functions.

**Paso 6 — Secrets de las Edge Functions.**
Dashboard → Edge Functions → Secrets. Van las server-side de `.env.example`:
`TABLE_SESSION_JWT_SECRET`, `VAPID_*`, `MP_CREDENTIALS_ENCRYPTION_KEY`.
Nunca con prefijo `VITE_`, nunca en el repo.

## Convención por carpeta

- `migrations/` — Migraciones SQL, una por cambio de schema, nombradas
  `YYYYMMDDHHMMSS_descripcion.sql` (formato Supabase CLI). Se aplican en orden.
  Toda tabla de negocio lleva `restaurant_id` + política RLS
  (ver `docs/02-arquitectura.md`).

  Regla de edición, según en qué etapa estemos:
  - **Mientras no estén aplicadas a ningún entorno compartido** (hoy, fase 0),
    se editan **en su lugar**. Es preferible a acumular migraciones correctivas
    de algo que todavía no existe en ninguna base. Reset + reaplicar todo.
  - **Una vez aplicadas a un entorno compartido o a producción**, se congelan:
    todo cambio va en una migración nueva. A partir de ahí, editar una vieja
    deja las bases desincronizadas sin que nada lo avise.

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
