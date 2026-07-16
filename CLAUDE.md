# Mesa SaaS — Contexto del proyecto

> Plataforma SaaS multi-tenant para restaurantes: el cliente escanea un QR/NFC en la mesa,
> se abre una sesión de mesa, pide desde el navegador, pide la cuenta y paga con Mercado Pago.
> Nombre comercial: a definir. Slug técnico: `mesa-saas`.

## Documentación obligatoria

Antes de escribir código, leé los documentos en `docs/` en este orden:

1. `docs/01-objetivos.md` — visión, usuarios, alcance del MVP y modelo de negocio
2. `docs/02-arquitectura.md` — stack, multi-tenancy, modelo de datos, seguridad
3. `docs/03-features.md` — especificación funcional por módulo
4. `docs/04-frontend.md` — apps, guías de diseño y uso del skill `impeccable`
5. `docs/05-tasks.md` — plan de fases y checklist de tareas (documento vivo)

Estos documentos son la fuente de verdad. Si una decisión de implementación
contradice algo escrito ahí, frenás y preguntás antes de seguir.

## Enfoque multi-agente

Este proyecto se trabaja con subagentes especializados definidos en `.claude/agents/`:

| Agente | Rol | Cuándo delegarle |
|---|---|---|
| `db-architect` | Schema Postgres, RLS, migraciones Supabase | Todo cambio de modelo de datos o políticas de seguridad |
| `backend-dev` | Edge Functions, integraciones (Mercado Pago, Web Push), lógica de negocio | Endpoints, webhooks, notificaciones |
| `frontend-dev` | Las dos PWAs (cliente y staff), UI/UX | Todo lo visual e interactivo |
| `qa-reviewer` | Revisión de código, seguridad multi-tenant, tests | Al cerrar cada tarea de `docs/05-tasks.md` |

Reglas de orquestación:

- El hilo principal actúa como **orquestador**: planifica, delega y consolida. No implementa directo salvo cambios triviales.
- Cada tarea de `docs/05-tasks.md` se delega al agente que corresponda. Al completarse, `qa-reviewer` la revisa **antes** de marcarla como hecha.
- Tareas independientes (ej. schema + mockup de UI) pueden delegarse en paralelo.
- Los subagentes devuelven un resumen corto: qué hicieron, qué archivos tocaron, qué falta.

## Convenciones

- **Idioma**: código, nombres de variables y commits en inglés. Comentarios, docs y UI en español (variante rioplatense: "vos", tono simple).
- **Terminología de dominio** (usar consistente en código y UI):
  - `table_session` = sesión de mesa (una visita de clientes a una mesa)
  - `order` / pedido — nunca "fulfillment"; en UI decir "procesamiento del pedido"
  - Roles: `superadmin` (nosotros), `admin` (dueño/caja del restaurante), `waiter` (mesero)
- **Commits**: convencionales (`feat:`, `fix:`, `chore:`...), en inglés, uno por unidad lógica.
- **TypeScript estricto** en todo el monorepo. Nada de `any` sin justificación en comentario.
- **Multi-tenancy es sagrado**: toda tabla de negocio lleva `restaurant_id` y política RLS. Ninguna query desde el cliente puede saltarse RLS. `service_role` solo en Edge Functions.
- Secretos **nunca** en el repo: usar `.env.local` (gitignoreado) y secrets de Supabase.

## Comandos del monorepo

(Mantener esta sección actualizada.)

```bash
pnpm install      # instala todas las dependencias del workspace
pnpm dev          # levanta apps/client (:5173) y apps/staff (:5174) en paralelo
pnpm build        # typecheck + build de producción de cada paquete
pnpm typecheck    # tsc --noEmit en apps y packages
pnpm test         # vitest run en todo el workspace
```

> La DB se gestiona por ahora pegando las migraciones de `supabase/migrations/`
> **en orden** en el SQL Editor de Supabase (no hay CLI ni Docker local; ver
> `supabase/README.md`). Las credenciales van en `.env.local` a partir de
> `.env.example`.

## Flujo de trabajo por tarea

1. Leer la tarea en `docs/05-tasks.md` y los docs relacionados.
2. Proponer un plan corto (qué archivos, qué enfoque). Si hay ambigüedad, preguntar.
3. Delegar al subagente correspondiente.
4. Pasar el resultado por `qa-reviewer`.
5. Marcar la tarea como completada en `docs/05-tasks.md` (checkbox) y anotar decisiones nuevas en el doc que corresponda.
