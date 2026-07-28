# Mesa SaaS

Plataforma SaaS multi-tenant para restaurantes. El comensal escanea un QR o acerca el
celular a un tag NFC en la mesa, pide desde el navegador, pide la cuenta y paga con
Mercado Pago. El personal recibe todo en tiempo real. **Sin hardware propio, sin app
para descargar, sin registro del comensal.**

Se vende por suscripción fija mensual a cada restaurante. No hay comisión por transacción:
cada local conecta su propia cuenta de Mercado Pago y cobra el 100%.

## Estado

**Fase 0 (fundaciones) cerrada y verificada contra una base real.** El schema, las políticas
de aislamiento entre restaurantes y la suite de tests corren en verde sobre un proyecto
Supabase. Fase 1 (mesa digital) es la próxima.

El plan completo y el avance por fase están en [`docs/05-tasks.md`](docs/05-tasks.md).

## Cómo funciona

```
Comensal                      Supabase                        Staff
────────                      ────────                        ─────
escanea QR  ──────────►  open-session (Edge Function)
                              │
                              ├─ crea table_session  ─────►  Web Push al mozo
                              └─ devuelve JWT de mesa         Realtime al dashboard
                                                              de caja
pide del menú  ────────►  orders / order_items
                              │                        ◄────  el mozo avanza estados
pide la cuenta ────────►  create-payment (Mercado Pago)
                              │
paga  ─────────────────►  mp-webhook  ──► cierra la mesa ──►  aviso a caja
```

El comensal **no tiene usuario**: opera con un JWT de sesión de mesa que emite la Edge
Function al validar el QR, con expiración de ~4 horas.

## Stack

| Capa | Tecnología |
|---|---|
| Frontend | React 19 + Vite 6 + TypeScript, Tailwind 4, PWA |
| Datos/estado | TanStack Query + cliente Supabase |
| Backend | Supabase — Postgres, Auth, Realtime, Storage |
| Lógica server | Supabase Edge Functions (Deno) |
| Pagos | Mercado Pago Checkout Pro, credenciales por restaurante |
| Notificaciones | Web Push (VAPID) + Supabase Realtime |
| Repo | Monorepo pnpm workspaces |

## Estructura

```
apps/client        PWA del comensal (menú, pedido, cuenta, pago)
apps/staff         PWA del personal (panel de mozo, dashboard de caja, ABM)
packages/shared    Tipos de dominio compartidos entre las dos apps
supabase/          Migraciones SQL, RLS, seed, tests de aislamiento, Edge Functions
docs/              Especificación del producto — fuente de verdad
```

## Arranque

Requiere **Node ≥ 22**, **pnpm ≥ 9** y un proyecto Supabase con **Postgres ≥ 15**.

```bash
pnpm install
```

**1. Credenciales.** Copiá `.env.example` a `.env.local` y completá los valores. El archivo
documenta de dónde sale cada uno. Las variables con prefijo `VITE_` son las únicas que
llegan al navegador — la `service_role` nunca lleva ese prefijo.

**2. Base de datos.** Seguí el runbook de [`supabase/README.md`](supabase/README.md): reset,
migraciones en orden, seed y test de aislamiento. Hay tres puntos de control donde hay que
frenar si el resultado no es el esperado.

**3. Levantar las apps.**

```bash
pnpm dev
```

`apps/client` en http://localhost:5173 y `apps/staff` en http://localhost:5174.

Usuarios demo que deja el seed (password `demo1234`):
`admin@demo.test`, `mozo1@demo.test`, `mozo2@demo.test`.

## Comandos

```bash
pnpm dev          # levanta las dos apps en paralelo
pnpm build        # typecheck + build de producción
pnpm typecheck    # tsc --noEmit en apps y packages
pnpm test         # vitest run en todo el workspace
```

## Multi-tenancy

Es la restricción central del proyecto: **una sola base compartida, aislada por
Row Level Security de Postgres.**

- Toda tabla de negocio lleva `restaurant_id` y su política RLS.
- Las claves foráneas entre tablas del mismo tenant son **compuestas** e incluyen
  `restaurant_id`. Apuntar a una fila de otro restaurante no es algo que se valide:
  es algo que la base no puede representar.
- `service_role` vive únicamente dentro de Edge Functions. Nunca en el frontend.
- El aislamiento se verifica con [`supabase/tests/rls_isolation.sql`](supabase/tests/rls_isolation.sql),
  que prueba en las dos direcciones (A no ve a B **y** B no ve a A).

Los casos de prueba están especificados en [`docs/06-rls-test-cases.md`](docs/06-rls-test-cases.md).

## Documentación

La carpeta `docs/` es la fuente de verdad. Si una decisión de implementación la contradice,
se frena y se discute antes de seguir.

| | |
|---|---|
| [`01-objetivos.md`](docs/01-objetivos.md) | Visión, usuarios, alcance del MVP, modelo de negocio |
| [`02-arquitectura.md`](docs/02-arquitectura.md) | Stack, multi-tenancy, modelo de datos, escalabilidad, seguridad |
| [`03-features.md`](docs/03-features.md) | Especificación funcional por módulo |
| [`04-frontend.md`](docs/04-frontend.md) | Guías de diseño de las dos PWAs |
| [`05-tasks.md`](docs/05-tasks.md) | Plan por fases y avance — documento vivo |
| [`06-rls-test-cases.md`](docs/06-rls-test-cases.md) | Casos de prueba de aislamiento |

## Convenciones

- Código, nombres y mensajes de commit en **inglés**. Comentarios, documentación e
  interfaz en **español rioplatense**.
- TypeScript estricto. Nada de `any` sin justificación al lado.
- Commits convencionales (`feat:`, `fix:`, `chore:`), uno por unidad lógica.
- Secretos nunca en el repo: `.env.local` está gitignoreado y los secretos de servidor
  van en los secrets de Supabase.
