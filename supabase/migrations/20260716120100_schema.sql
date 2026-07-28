-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ Schema inicial (tablas core)                                               ║
-- ║ Modelo de datos según docs/02-arquitectura.md.                             ║
-- ╚══════════════════════════════════════════════════════════════════════════╝
--
-- ─── Convención: FKs compuestas con restaurant_id ────────────────────────────
-- Toda referencia entre tablas del MISMO tenant es una FK compuesta que incluye
-- restaurant_id, contra un `unique (restaurant_id, id)` del lado padre:
--
--     foreign key (restaurant_id, table_id) references public.tables (restaurant_id, id)
--
-- El motivo: una policy RLS que solo valide `restaurant_id = mi_tenant` deja
-- pasar una fila con restaurant_id propio pero FK apuntando a una fila de otro
-- restaurante (ej. abrir una sesión "mía" sobre la mesa del vecino). Chequear eso
-- policy por policy con un `exists (...)` es fácil de olvidar y caro de leer; con
-- la FK compuesta el caso es directamente imposible de representar, y las policies
-- se quedan con una sola condición de tenant.
--
-- Consecuencia práctica: `unique (restaurant_id, id)` en toda tabla que sea
-- destino de una FK intra-tenant. Ese índice además cumple la regla de
-- docs/02 ("restaurant_id indexado, alcanza con que sea prefijo"), así que
-- reemplaza al índice suelto de restaurant_id en vez de sumarse a él.
--
-- ⚠️ Requiere Postgres >= 15 por la sintaxis `on delete set null (columna)`:
-- sin la lista de columnas, un SET NULL sobre una FK compuesta también anularía
-- restaurant_id, que es NOT NULL. Supabase corre 15+ desde 2023.

-- ─── Tenants ─────────────────────────────────────────────────────────────────
create table public.restaurants (
  id                  uuid primary key default gen_random_uuid(),
  name                text not null,
  slug                text not null unique,
  -- Credenciales MP cifradas app-level. NUNCA se exponen al frontend.
  mp_access_token     text,
  mp_public_key       text,
  subscription_status text not null default 'active'
                       check (subscription_status in ('active', 'suspended')),
  logo_url            text,
  primary_color       text,
  created_at          timestamptz not null default now()
);

create table public.branches (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  name          text not null,
  address       text,
  -- Destino de la FK compuesta de tables. Cubre además el filtro por tenant
  -- (por eso no hay un índice suelto de restaurant_id).
  unique (restaurant_id, id)
);

-- Perfil del usuario staff. id = auth.users.id.
create table public.users_profile (
  id            uuid primary key references auth.users (id) on delete cascade,
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  role          text not null check (role in ('admin', 'waiter')),
  display_name  text not null,
  -- Destino de las FKs compuestas de waiter_tables y push_subscriptions.
  unique (restaurant_id, id)
);

-- ─── Mesas ───────────────────────────────────────────────────────────────────
create table public.tables (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  branch_id     uuid,
  number        integer not null,
  qr_token      uuid not null default gen_random_uuid() unique,
  is_active     boolean not null default true,
  unique (restaurant_id, number),
  -- Destino de las FKs compuestas de waiter_tables y table_sessions.
  unique (restaurant_id, id),
  -- La sucursal tiene que ser del mismo restaurante que la mesa.
  -- set null acotado a branch_id: restaurant_id es NOT NULL y no se toca.
  foreign key (restaurant_id, branch_id)
    references public.branches (restaurant_id, id)
    on delete set null (branch_id)
);
-- Lado hijo de la FK compuesta (evita el seq scan al borrar una sucursal) y
-- resuelve "mesas de esta sucursal", que es como se imprimen los QR. La tabla es
-- chica (decenas de filas por tenant): el costo de escritura es despreciable.
create index idx_tables_branch on public.tables (restaurant_id, branch_id);

-- Asignación mesero ↔ mesa.
-- Lleva restaurant_id (regla de CLAUDE.md: toda tabla de negocio lo lleva) y con
-- él las dos patas quedan ancladas al mismo tenant por FK compuesta: no existe
-- forma de asignar el mesero de un restaurante a la mesa de otro.
create table public.waiter_tables (
  restaurant_id uuid not null,
  waiter_id     uuid not null,
  table_id      uuid not null,
  -- restaurant_id al frente de la PK: cumple la regla de "restaurant_id indexado"
  -- y cubre por prefijo la FK (restaurant_id, waiter_id) para el cascade.
  primary key (restaurant_id, waiter_id, table_id),
  foreign key (restaurant_id, waiter_id)
    references public.users_profile (restaurant_id, id) on delete cascade,
  foreign key (restaurant_id, table_id)
    references public.tables (restaurant_id, id) on delete cascade
);
-- (table_id, waiter_id) = exactamente el filtro de app.waiter_owns_table(), el
-- helper más caliente del archivo de RLS (lo evalúan las policies de tables,
-- table_sessions, orders y payments). Con las dos columnas en el índice se
-- resuelve por index-only scan, sin tocar el heap. Sirve además para el cascade
-- de la FK (restaurant_id, table_id) al borrar una mesa.
create index idx_waiter_tables_table on public.waiter_tables (table_id, waiter_id);

-- ─── Sesiones de mesa ─────────────────────────────────────────────────────────
create table public.table_sessions (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  table_id      uuid not null,
  status        text not null default 'open'
                 check (status in ('open', 'ordering', 'bill_requested', 'paid', 'closed')),
  opened_at     timestamptz not null default now(),
  closed_at     timestamptz,
  -- Destino de las FKs compuestas de orders, payments y events_log.
  unique (restaurant_id, id),
  -- Sin esto, el admin de A podía abrir una sesión sobre la mesa de B y, por el
  -- índice único de abajo, dejarla inutilizable para siempre.
  foreign key (restaurant_id, table_id)
    references public.tables (restaurant_id, id) on delete restrict
);
create index idx_table_sessions_table on public.table_sessions (table_id);
-- Dashboard en vivo: "mesas abiertas de mi restaurante". Parcial: se mantiene
-- chico para siempre porque solo indexa sesiones vivas. No reemplaza al unique
-- (restaurant_id, id), que es el que sirve para las consultas históricas.
create index idx_table_sessions_live on public.table_sessions (restaurant_id)
  where status <> 'closed';
-- Una sola sesión NO cerrada por mesa (comensales comparten sesión).
create unique index uq_open_session_per_table
  on public.table_sessions (table_id)
  where status <> 'closed';

-- ─── Menú ─────────────────────────────────────────────────────────────────────
create table public.menu_categories (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  name          text not null,
  sort_order    integer not null default 0,
  is_active     boolean not null default true,
  -- Destino de la FK compuesta de menu_items.
  unique (restaurant_id, id)
);
-- El menú se lee siempre igual: categorías activas del tenant, en orden. Parcial
-- para que no pese lo que está apagado.
create index idx_menu_categories_active_sorted
  on public.menu_categories (restaurant_id, sort_order)
  where is_active;

-- ⚠️ is_available y archived_at NO son lo mismo, y confundirlos se ve en la carta
-- del comensal:
--   • is_available = false → "hoy no hay". El plato SE MUESTRA, marcado como
--     agotado (F2 de docs/03-features.md es explícito: no se oculta). Es del día.
--   • archived_at not null → "esto ya no lo vendemos". El plato DESAPARECE del
--     menú del comensal, pero el staff lo sigue viendo en el ABM para poder
--     restaurarlo. Es reversible: archivar es poner la fecha, restaurar es
--     ponerla en null.
-- El ABM archiva, nunca borra: no hay policy de DELETE sobre esta tabla (ver el
-- archivo de RLS). Timestamp en vez de booleano porque además dice CUÁNDO se
-- archivó, que sirve para ordenar la lista de archivados y para auditoría.
--
-- Nota de consistencia: menu_categories usa `is_active` para este mismo concepto
-- (`menu_categories.is_active = false` ≡ categoría archivada). Son dos nombres
-- para la misma idea y está asumido; si algún día se unifica, que sea a propósito
-- y en una migración sola, no mezclando semánticas por tabla.
create table public.menu_items (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null references public.restaurants (id) on delete restrict,
  category_id   uuid not null,
  name          text not null,
  description   text,
  price         numeric(12, 2) not null check (price >= 0),
  image_url     text,
  is_available  boolean not null default true,
  archived_at   timestamptz,
  -- Sin unique (restaurant_id, id): ninguna FK apunta acá (order_items referencia
  -- menu_items(id) a secas), así que sería un índice que solo se paga al escribir.
  -- El prefijo restaurant_id ya lo cubre idx_menu_items_category.
  --
  -- La categoría tiene que ser del mismo restaurante que el ítem.
  foreign key (restaurant_id, category_id)
    references public.menu_categories (restaurant_id, id) on delete restrict
);
-- Cubre el render del menú ("ítems del tenant por categoría") y el chequeo de
-- la FK compuesta al borrar una categoría. No es parcial por archived_at a
-- propósito: el ABM necesita listar justamente los archivados.
create index idx_menu_items_category on public.menu_items (restaurant_id, category_id);

-- ─── Pedidos ────────────────────────────────────────────────────────────────
create table public.orders (
  id               uuid primary key default gen_random_uuid(),
  restaurant_id    uuid not null references public.restaurants (id) on delete restrict,
  table_session_id uuid not null,
  status           text not null default 'sent'
                    check (status in ('sent', 'preparing', 'delivered', 'cancelled')),
  created_at       timestamptz not null default now(),
  foreign key (restaurant_id, table_session_id)
    references public.table_sessions (restaurant_id, id) on delete restrict
);
-- Compuesto (restaurant_id, created_at desc): cubre por prefijo el filtro por
-- tenant de RLS y encima resuelve el orden del panel de cocina/caja ("últimos
-- pedidos") sin sort. Por eso no hace falta un índice suelto de restaurant_id.
create index idx_orders_restaurant_created on public.orders (restaurant_id, created_at desc);
-- La cuenta de la mesa es "pedidos de esta sesión en orden cronológico": con
-- created_at adentro sale sin sort. Cubre también el chequeo de la FK compuesta.
create index idx_orders_session on public.orders (table_session_id, created_at);

-- Única tabla del modelo SIN restaurant_id (decisión tomada: es la más grande del
-- sistema —~44M filas/año proyectadas— y se aísla por join con orders, que sí lo
-- tiene; tampoco tiene ninguna policy de escritura, así que desde el cliente no
-- hay vector).
--
-- ⚠️ OBLIGACIONES PARA backend-dev (la Edge Function de pedidos corre con
-- service_role: sin RLS y sin FK compuesta que la frene, así que acá no hay red):
--   1. Validar que cada menu_item_id pertenezca al restaurant_id de la sesión.
--      Es lo único que cierra el sub-caso 15 de docs/06-rls-test-cases.md (ítem de
--      otro tenant colado en un pedido propio).
--   2. Rechazar pedidos contra sesiones en bill_requested / paid / closed. La DB
--      no lo impide (la FK solo exige que la sesión exista) y un pedido que entra
--      después de pedir la cuenta no queda en ningún total: ya se cobró. Es CA de
--      docs/03-features.md (F3).
--   3. Completar item_name además de unit_price: los dos son snapshot.
create table public.order_items (
  id           uuid primary key default gen_random_uuid(),
  order_id     uuid not null references public.orders (id) on delete cascade,
  menu_item_id uuid not null references public.menu_items (id) on delete restrict,
  qty          integer not null check (qty > 0),
  -- Snapshot del precio Y del nombre al momento del pedido: cambiar el menú no
  -- altera pedidos pasados. Sin item_name, renombrar un plato reescribiría
  -- retroactivamente todos los tickets históricos, que es justo lo que un ticket
  -- no puede hacer. menu_item_id queda para trazar contra el menú actual.
  unit_price   numeric(12, 2) not null check (unit_price >= 0),
  item_name    text not null,
  notes        text
);
create index idx_order_items_order on public.order_items (order_id);

-- ─── Pagos ────────────────────────────────────────────────────────────────────
create table public.payments (
  id               uuid primary key default gen_random_uuid(),
  restaurant_id    uuid not null references public.restaurants (id) on delete restrict,
  table_session_id uuid not null,
  -- Único para idempotencia del webhook de MP (reintentos no duplican).
  mp_payment_id    text unique,
  amount           numeric(12, 2) not null check (amount >= 0),
  status           text not null default 'pending'
                    check (status in ('pending', 'approved', 'rejected')),
  method           text not null default 'mp'
                    check (method in ('mp', 'cash', 'pos')),
  created_at       timestamptz not null default now(),
  -- Plata: un pago no puede quedar colgado de la sesión de otro restaurante.
  foreign key (restaurant_id, table_session_id)
    references public.table_sessions (restaurant_id, id) on delete restrict
);
-- Mismo criterio que orders: el compuesto cubre el filtro por tenant y ordena
-- el historial de cobros del día.
create index idx_payments_restaurant_created on public.payments (restaurant_id, created_at desc);
create index idx_payments_session on public.payments (table_session_id);
-- Una sesión se cobra UNA sola vez. Es la invariante que evita el doble cobro
-- cuando se cruzan los dos caminos de alta (mp-webhook y register_manual_payment):
-- el chequeo dentro de la RPC gana la carrera normal, y esto la gana siempre.
-- Ojo si algún día entra "dividir la cuenta" (backlog): ahí este índice cambia a
-- (table_session_id, payer_ref) o se cae, y hay que rehacer el razonamiento.
create unique index uq_one_approved_payment_per_session
  on public.payments (table_session_id)
  where status = 'approved';

-- ─── Web Push ─────────────────────────────────────────────────────────────────
-- restaurant_id no es redundante con user_id: la Edge Function `notify` corre con
-- service_role (sin RLS) y resuelve "suscripciones de los meseros de la mesa X"
-- con un join. Tener la columna permite que ese query lleve un
-- `where restaurant_id = $1` como guardarraíl, en vez de confiar en el join.
create table public.push_subscriptions (
  id            uuid primary key default gen_random_uuid(),
  restaurant_id uuid not null,
  user_id       uuid not null,
  endpoint      text not null unique,
  keys_p256dh   text not null,
  keys_auth     text not null,
  created_at    timestamptz not null default now(),
  foreign key (restaurant_id, user_id)
    references public.users_profile (restaurant_id, id) on delete cascade
);
-- (restaurant_id, user_id) = el filtro exacto de la policy push_subscriptions_self
-- y el del guardarraíl de `notify`. Cubre además el cascade al borrar un perfil.
create index idx_push_subscriptions_user on public.push_subscriptions (restaurant_id, user_id);

-- ─── Auditoría ──────────────────────────────────────────────────────────────
create table public.events_log (
  id               uuid primary key default gen_random_uuid(),
  restaurant_id    uuid not null references public.restaurants (id) on delete restrict,
  table_session_id uuid,
  type             text not null check (type in (
                     'session_opened', 'order_created', 'order_status_changed',
                     'bill_requested', 'payment_approved', 'session_closed'
                   )),
  payload          jsonb not null default '{}'::jsonb,
  created_at       timestamptz not null default now(),
  -- set null acotado a table_session_id (restaurant_id es NOT NULL): un evento
  -- sobrevive al borrado de su sesión, pero nunca queda apuntando a otro tenant.
  foreign key (restaurant_id, table_session_id)
    references public.table_sessions (restaurant_id, id)
    on delete set null (table_session_id)
);
-- La auditoría siempre se lee como "últimos eventos del tenant": el compuesto
-- cubre filtro + orden de una.
create index idx_events_log_restaurant_created on public.events_log (restaurant_id, created_at desc);
create index idx_events_log_session on public.events_log (table_session_id);
