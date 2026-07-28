-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ Row Level Security (aislamiento multi-tenant)                              ║
-- ║                                                                            ║
-- ║ Principios (docs/02-arquitectura.md):                                      ║
-- ║  • RLS activo en TODAS las tablas de negocio.                              ║
-- ║  • Staff scopeado por app.current_restaurant_id() (claim del JWT).         ║
-- ║  • waiter: solo sus mesas asignadas donde aplica; admin: todo su tenant.   ║
-- ║  • service_role (Edge Functions) bypassa RLS por diseño de Supabase.       ║
-- ║  • El comensal (anon) no toca tablas de negocio salvo menú público.        ║
-- ╚══════════════════════════════════════════════════════════════════════════╝

-- ─── Premisa: los grants por defecto de Supabase ─────────────────────────────
-- Todo este archivo asume el arranque estándar de un proyecto Supabase: `anon` y
-- `authenticated` tienen USAGE sobre `public` y ALL sobre sus tablas, vía
-- `alter default privileges` (está replicado en supabase/reset.sql, paso 2).
-- Es decir: el grant abre la puerta y la policy decide quién pasa. Con RLS activo
-- y sin policy, el resultado es 0 filas (deny by default).
--
-- De ahí que `restaurants` sea la excepción y necesite un REVOKE explícito: el
-- grant por defecto alcanzaría el mp_access_token a nivel de privilegios, y ahí
-- la única barrera pasaría a ser la policy — que sí deja leer la fila propia. La
-- confidencialidad del token la sostiene el grant de columnas, no la policy. Si
-- algún día el proyecto arranca con otros grants (o alguien corre `grant all on
-- all tables in schema public`), este archivo hay que releerlo entero.

-- ─── Performance: por qué los helpers van entre (select ...) ─────────────────
-- Los helpers STABLE sin argumentos (app.current_restaurant_id, app.is_admin,
-- auth.uid) se escriben SIEMPRE envueltos en una subquery escalar:
--
--     using (restaurant_id = (select app.current_restaurant_id()))
--
-- Llamados directo dentro de un using/with check, Postgres los re-evalúa una vez
-- por fila. Envueltos, el planner los resuelve como InitPlan: una sola vez por
-- query. Misma semántica, muchísimo menos trabajo en tablas grandes.
--
-- Los helpers que reciben una columna (waiter_owns_table, waiter_owns_session,
-- restaurant_is_active, menu_category_is_active) NO se envuelven: su resultado
-- depende de la fila, así que envolverlos los convierte en subquery correlacionada
-- — cero ganancia y peor de leer.

-- ─── Qué NO hace falta chequear acá ──────────────────────────────────────────
-- Las FKs intra-tenant son compuestas con restaurant_id (ver el schema). Por eso
-- las policies de abajo se limitan a validar `restaurant_id = mi tenant` y no
-- repiten un `exists (...)` por cada FK para ver a qué restaurante apunta: si el
-- restaurant_id de la fila es el mío, sus FKs también lo son, garantizado por el
-- motor. Es a propósito: una policy que se olvida de un `exists` es un agujero
-- silencioso; una FK compuesta no se olvida.

-- ─── Helpers que consultan tablas ────────────────────────────────────────────
-- SECURITY DEFINER: corren como el owner (postgres) para (a) evitar recursión de
-- RLS cuando una policy consulta otra tabla con su propia policy, y (b) permitir
-- que anon evalúe restaurant_is_active sin tener SELECT sobre restaurants.
--
-- search_path fijo por seguridad, y con `pg_temp` listado AL FINAL a propósito:
-- si no se lo nombra, Postgres lo busca implícitamente PRIMERO, y cualquier
-- usuario puede crear objetos en su schema temporal. Un `create function
-- pg_temp.now()` antes de llamar a una definer alcanzaría para secuestrarla.

create or replace function app.waiter_owns_table(target_table_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.waiter_tables wt
    where wt.table_id = target_table_id
      and wt.waiter_id = auth.uid()
  )
$$;

create or replace function app.waiter_owns_session(target_session_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.table_sessions ts
    join public.waiter_tables wt on wt.table_id = ts.table_id
    where ts.id = target_session_id
      and wt.waiter_id = auth.uid()
  )
$$;

create or replace function app.restaurant_is_active(rid uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.restaurants r
    where r.id = rid and r.subscription_status = 'active'
  )
$$;

-- Para que el menú público no muestre ítems de categorías apagadas. Definer para
-- no depender de que anon tenga policy/privilegio de SELECT sobre menu_categories
-- dentro de la evaluación de otra policy.
create or replace function app.menu_category_is_active(target_category_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.menu_categories c
    where c.id = target_category_id
      and c.is_active
  )
$$;

grant execute on function
  app.waiter_owns_table(uuid),
  app.waiter_owns_session(uuid),
  app.restaurant_is_active(uuid),
  app.menu_category_is_active(uuid)
to anon, authenticated, service_role;

-- ─── Activar RLS en todo ──────────────────────────────────────────────────────
alter table public.restaurants        enable row level security;
alter table public.branches           enable row level security;
alter table public.users_profile      enable row level security;
alter table public.tables             enable row level security;
alter table public.waiter_tables      enable row level security;
alter table public.table_sessions     enable row level security;
alter table public.menu_categories    enable row level security;
alter table public.menu_items         enable row level security;
alter table public.orders             enable row level security;
alter table public.order_items        enable row level security;
alter table public.payments           enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.events_log         enable row level security;

-- ─── restaurants ──────────────────────────────────────────────────────────────
-- El token de MP vive en esta tabla y NO se expone al frontend. Lo que garantiza
-- eso es el GRANT de columnas de abajo, no la ausencia de policies.
revoke select on public.restaurants from anon, authenticated;

-- ┌ GRANT y POLICY son dos capas independientes, y las dos tienen que dar OK ───┐
-- │  • GRANT  → QUÉ COLUMNAS puede tocar el rol. Es un privilegio de tabla, se  │
-- │    evalúa ANTES que RLS y cuando deniega tira 42501: falla ruidosamente.    │
-- │  • POLICY → QUÉ FILAS ve o toca, dentro de esas columnas. Se evalúa después │
-- │    y cuando deniega devuelve 0 filas sin error: falla en silencio.          │
-- └────────────────────────────────────────────────────────────────────────────┘
--
-- Regla de Postgres que hay que tener presente acá, porque ya nos costó un bug:
-- en un UPDATE, las policies de SELECT se aplican a TODA lectura de la tabla que
-- haga el comando — el `WHERE` tanto como el `RETURNING`. No alcanza con el
-- `using` de la policy de UPDATE.
--
--     update public.restaurants set logo_url = '...' where id = '<mi id>';
--
-- ese `where` lee la columna id, así que la fila tiene que pasar primero por una
-- policy permisiva de SELECT. Cuando esta tabla tenía solo la policy de UPDATE,
-- ninguna fila era visible, el WHERE no matcheaba nada y el update afectaba 0
-- filas SIN tirar error (el grant de columnas estaba, así que no había 42501).
-- Falla silenciosa, la peor clase. Referencia: manual de Postgres, "Row Security
-- Policies" → tabla "Policies Applied by Command Type": para UPDATE aplican las
-- policies de SELECT sobre las filas existentes y las nuevas, cuando el comando
-- las lee.
--
-- Moraleja: el grant no reemplaza a la policy ni al revés. Acá hacen falta las
-- tres piezas — grant de columnas, policy de SELECT y policy de UPDATE.
grant select (id, name, slug, logo_url, primary_color) on public.restaurants to authenticated;
grant update (logo_url, primary_color) on public.restaurants to authenticated;

-- SELECT para CUALQUIER staff del tenant, no solo el admin: el panel muestra
-- nombre y logo del local en el header, y el mozo también lo ve. Ampliar el
-- alcance no filtra nada, porque lo que protege los secretos es el grant de
-- arriba y no esta policy: mp_access_token, mp_public_key y subscription_status
-- quedan fuera de la lista otorgada, así que `select *` y `select
-- mp_access_token` siguen dando 42501 para TODO rol cliente, incluido el admin
-- dueño del restaurante. (subscription_status también queda afuera a propósito:
-- a quién se le suspendió el servicio es asunto entre la plataforma y ese
-- cliente, no algo que el panel tenga que poder leer de la tabla.)
create policy restaurants_staff_select
  on public.restaurants for select
  to authenticated
  using (id = (select app.current_restaurant_id()));

-- El UPDATE sigue siendo solo del admin y solo sobre branding: el grant acota
-- QUÉ columnas (logo_url, primary_color), la policy acota QUÉ fila (la suya).
-- Nota para frontend: con la policy de SELECT arriba, ahora sí se puede usar
-- `.select('id,name,slug,logo_url,primary_color')` después del update para
-- releer el branding. Lo que NO se puede es `.select()` pelado: PostgREST lo
-- traduce a `returning *` y eso choca contra el grant de columnas con 42501.
create policy restaurants_admin_update
  on public.restaurants for update
  to authenticated
  using (id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- Branding público: función por slug, NO vista. Una vista es una lista, y una
-- lista se descarga entera: con `select * from restaurant_public` cualquier
-- anónimo se bajaba la cartera completa de clientes de la plataforma (cuántos
-- somos, cómo se llaman, cuándo entró uno nuevo). El comensal nunca necesita esa
-- lista: siempre llega por un slug o un QR concreto, o sea de a un restaurante.
--
-- Devuelve solo columnas de branding. Ni mp_* ni subscription_status: a qué
-- cliente se le suspendió el servicio es información comercial entre la
-- plataforma y ese cliente. Un tenant suspendido igual resuelve su branding (el
-- menú ya le sale vacío por app.restaurant_is_active), así el 404 no delata
-- quién está al día y quién no.
drop view if exists public.restaurant_public;

create or replace function public.get_restaurant_by_slug(target_slug text)
returns table (
  id            uuid,
  name          text,
  slug          text,
  logo_url      text,
  primary_color text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select r.id, r.name, r.slug, r.logo_url, r.primary_color
  from public.restaurants r
  where r.slug = target_slug
$$;

revoke all on function public.get_restaurant_by_slug(text) from public;
grant execute on function public.get_restaurant_by_slug(text) to anon, authenticated;

-- ─── branches ───────────────────────────────────────────────────────────────
-- Cualquier staff lee las sucursales de su tenant (la mesa muestra a cuál
-- pertenece); el ABM es del admin, como todo el resto de F7.
-- Antes esto era una sola policy `for all` sin is_admin(): un mozo podía borrar
-- las sucursales del local y, como tables → branches es `on delete set null`,
-- dejar todas las mesas huérfanas de sucursal de un saque.
create policy branches_staff_select
  on public.branches for select
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()));

create policy branches_admin_write
  on public.branches for all
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- ─── users_profile ────────────────────────────────────────────────────────────
-- Cualquier staff lee los perfiles de su tenant; solo el admin los modifica.
create policy users_profile_tenant_select
  on public.users_profile for select
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()));

create policy users_profile_admin_write
  on public.users_profile for all
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- ─── tables ─────────────────────────────────────────────────────────────────
-- admin ve/gestiona todas las mesas del tenant; waiter solo las asignadas.
create policy tables_select
  on public.tables for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_table(id))
  );

create policy tables_admin_write
  on public.tables for all
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- ─── waiter_tables ────────────────────────────────────────────────────────────
-- admin gestiona las asignaciones de su tenant; el waiter lee las suyas.
-- OJO con el modelo de policies: las permisivas se OR-ean entre sí, así que cada
-- una tiene que ser segura POR SÍ SOLA. Si la de abajo no filtrara por tenant,
-- alcanzaría con ser admin de cualquier restaurante para leer las asignaciones de
-- todos (era el caso: la condición de tenant vivía solo en la otra policy).
create policy waiter_tables_admin_write
  on public.waiter_tables for all
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

create policy waiter_tables_self_select
  on public.waiter_tables for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and waiter_id = (select auth.uid())
  );

-- ─── table_sessions ────────────────────────────────────────────────────────────
-- Misma condición para leer y escribir (mi tenant + admin o mesa asignada), pero
-- una policy por comando en vez de un `for all`: así NO hay policy de DELETE.
-- Una sesión no se borra nunca desde el cliente — el historial de F7 y los totales
-- del día cuelgan de estas filas, y borrar una se lleva puesto de qué se cobró.
-- Cerrar es un UPDATE de status, no un DELETE. Mismo criterio que con los platos.
-- (Tres policies, pero solo una aplica por comando: no se evalúa el predicado dos
-- veces como pasaba cuando había un `for select` además del `for all`.)
create policy table_sessions_staff_select
  on public.table_sessions for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_table(table_id))
  );

create policy table_sessions_staff_insert
  on public.table_sessions for insert
  to authenticated
  with check (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_table(table_id))
  );

create policy table_sessions_staff_update
  on public.table_sessions for update
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_table(table_id))
  )
  with check (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_table(table_id))
  );

-- ─── menu_categories / menu_items ────────────────────────────────────────────
-- Lectura pública del menú (comensal, anon): solo activo, de tenants activos.
create policy menu_categories_public_select
  on public.menu_categories for select
  to anon
  using (is_active and app.restaurant_is_active(restaurant_id));

-- Tres condiciones, tres motivos distintos:
--   • restaurant_is_active: el tenant suspendido no tiene carta pública.
--   • menu_category_is_active: si la categoría no se ve, sus ítems tampoco.
--   • archived_at is null: el plato archivado no existe para el comensal.
-- Lo que NO está acá es is_available: los agotados SÍ se muestran, marcados como
-- tales (F2 de docs/03-features.md). Agotado ≠ archivado; ver el comentario del
-- schema sobre las dos columnas.
create policy menu_items_public_select
  on public.menu_items for select
  to anon
  using (
    app.restaurant_is_active(restaurant_id)
    and app.menu_category_is_active(category_id)
    and archived_at is null
  );

-- Staff: lee todo su menú (incluido lo no disponible y lo apagado); admin lo edita.
create policy menu_categories_staff_select
  on public.menu_categories for select
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()));

-- Mismo criterio que menu_items: el ABM archiva y no borra, así que INSERT y
-- UPDATE separados y ninguna policy de DELETE. Acá no hace falta columna nueva:
-- `is_active = false` YA es el archivo de una categoría (es la asimetría de
-- nombres anotada en el schema; el concepto es el mismo).
create policy menu_categories_admin_insert
  on public.menu_categories for insert
  to authenticated
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

create policy menu_categories_admin_update
  on public.menu_categories for update
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- El staff ve TODO su menú, incluido lo agotado y lo archivado: el ABM necesita
-- listar los archivados para poder restaurarlos.
create policy menu_items_staff_select
  on public.menu_items for select
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()));

-- INSERT y UPDATE separados, y ninguna policy de DELETE: el ABM archiva
-- (archived_at) en vez de borrar. No es solo una decisión de producto —
-- reversible, el admin puede volver a mostrar el plato— sino de performance:
-- order_items.menu_item_id es una FK `restrict` sin índice, así que CUALQUIER
-- delete sobre menu_items, incluso de un plato que nunca se pidió, dispara un
-- seq scan de la tabla más grande del modelo. Sin policy de DELETE el problema
-- no existe y no hace falta pagar ese índice.
create policy menu_items_admin_insert
  on public.menu_items for insert
  to authenticated
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

create policy menu_items_admin_update
  on public.menu_items for update
  to authenticated
  using (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()))
  with check (restaurant_id = (select app.current_restaurant_id()) and (select app.is_admin()));

-- ─── orders ─────────────────────────────────────────────────────────────────
-- Los pedidos del comensal se crean vía Edge Function (service_role). El staff
-- los ve y avanza estados. waiter solo los de sus mesas.
create policy orders_select
  on public.orders for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_session(table_session_id))
  );

create policy orders_staff_update
  on public.orders for update
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_session(table_session_id))
  )
  with check (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_session(table_session_id))
  );

-- ─── order_items ─────────────────────────────────────────────────────────────
-- Sin restaurant_id propio (docs/02): el aislamiento va por join con orders, que
-- sí lo tiene. Solo lectura; el alta la hace la Edge Function de pedidos.
create policy order_items_select
  on public.order_items for select
  to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_items.order_id
        and o.restaurant_id = (select app.current_restaurant_id())
        and ((select app.is_admin()) or app.waiter_owns_session(o.table_session_id))
    )
  );

-- ─── payments ─────────────────────────────────────────────────────────────────
-- MP se procesa por webhook (service_role). El staff LEE y nada más: `payments`
-- no tiene policy de INSERT, UPDATE ni DELETE para ningún rol cliente. El alta
-- tiene exactamente dos caminos: mp-webhook con service_role, o la RPC de abajo.
create policy payments_select
  on public.payments for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and ((select app.is_admin()) or app.waiter_owns_session(table_session_id))
  );

-- ─── Total de la sesión ──────────────────────────────────────────────────────
-- El total de una sesión, en un solo lugar. Lo van a necesitar también la cuenta
-- que ve el comensal y la preferencia de Mercado Pago; si cada uno lo recalcula
-- por su cuenta, el día que cambie la regla (propina, descuento, servicio) el
-- monto mostrado y el cobrado se separan, y eso se descubre con un cliente
-- enojado. Regla actual: suma de qty × unit_price de los pedidos NO cancelados.
--
-- SECURITY INVOKER a propósito (no lleva `security definer`): así el control de
-- acceso lo hace RLS sobre orders/order_items, gratis y sin duplicar reglas —
-- cada quien ve el total de las sesiones que ya puede ver, y anon obtiene 0
-- porque no ve ningún pedido. Cuando la llama register_manual_payment (definer),
-- corre con los permisos del owner y ve todo, que es lo que necesita.
create or replace function public.session_total(target_session_id uuid)
returns numeric
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce(sum(oi.qty * oi.unit_price), 0)::numeric(12, 2)
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
  where o.table_session_id = target_session_id
    and o.status <> 'cancelled'
$$;

-- ─── Pago manual (efectivo / POS) ────────────────────────────────────────────
-- Decisión de docs/06-rls-test-cases.md:11-13: el pago manual va por RPC
-- SECURITY DEFINER, no por policy de INSERT. Motivo: registrar el cobro no es
-- insertar una fila, son cuatro cosas que tienen que pasar juntas o no pasar
-- (payment aprobado + sesión cerrada + evento de auditoría + monto correcto).
-- Una policy solo puede validar la fila que le muestran; acá el monto lo calcula
-- el server con session_total(), y por eso `amount` NO es parámetro: si lo fuera,
-- el cliente podría declarar que la mesa consumió $0.
--
-- Vive en `public` y no en `app` porque PostgREST solo expone las funciones de
-- los schemas publicados del proyecto (`public`), y esto lo llama el panel de
-- staff con supabase.rpc(). Los helpers de `app` no se llaman desde afuera.
create or replace function public.register_manual_payment(
  target_session_id uuid,
  payment_method    text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_restaurant_id uuid;
  v_status        text;
  v_amount        numeric(12, 2);
  v_payment_id    uuid;
begin
  if payment_method not in ('cash', 'pos') then
    -- 'mp' entra por el webhook, jamás por acá.
    raise exception 'Método de pago inválido: % (solo cash o pos)', payment_method
      using errcode = '22023';
  end if;

  v_restaurant_id := app.current_restaurant_id();
  if v_restaurant_id is null then
    raise exception 'El JWT no tiene restaurant_id' using errcode = '42501';
  end if;

  -- Permisos ANTES de tocar la fila: el `for update` de abajo mantiene el lock
  -- hasta el fin de la transacción, así que si validáramos después, cualquier
  -- mozo podría trabar la sesión de cualquier mesa del local con solo pedir
  -- cobrarla. is_admin() todavía no dice nada del tenant (eso lo cierra el select
  -- de abajo, filtrado por el restaurant_id del JWT); waiter_owns_session() sí,
  -- porque waiter_tables está anclada al tenant por FK compuesta.
  if not (app.is_admin() or app.waiter_owns_session(target_session_id)) then
    raise exception 'No tenés permiso sobre esa mesa' using errcode = '42501';
  end if;

  -- El tenant sale del JWT, nunca de los parámetros. `for update` serializa a dos
  -- meseros marcando el pago de la misma mesa al mismo tiempo: el segundo entra
  -- recién cuando el primero terminó, y ahí ya encuentra el pago aprobado.
  select ts.status into v_status
  from public.table_sessions ts
  where ts.id = target_session_id
    and ts.restaurant_id = v_restaurant_id
  for update;

  if not found then
    -- Mismo error para "no existe" y "es de otro restaurante": no confirmamos la
    -- existencia de sesiones ajenas.
    raise exception 'La sesión no existe o no es de tu restaurante'
      using errcode = '42501';
  end if;

  -- Doble cobro: no alcanza con mirar el status. mp-webhook puede haber insertado
  -- el pago aprobado sin haber cerrado la sesión todavía, y una sesión en
  -- bill_requested con un pago MP en curso es un escenario normal (docs/03, F5).
  -- Miramos los payments, que es donde está la plata, no el status de la mesa.
  select p.id into v_payment_id
  from public.payments p
  where p.table_session_id = target_session_id
    and p.status = 'approved'
  limit 1;

  if found then
    -- Retry idempotente: el mozo tocó dos veces, o se le cortó el wifi y volvió a
    -- mandar. Devolvemos el pago que ya existe en vez de un error, así el panel
    -- muestra "cobrado" y no un rojo por algo que salió bien.
    return v_payment_id;
  end if;

  if v_status in ('paid', 'closed') then
    -- Cerrada pero sin pago aprobado: alguien la cerró a mano. No se cobra una
    -- mesa cerrada. errcode propio (→ 409 en PostgREST) para que el frontend lo
    -- distinga del 403 de permisos: acá el problema es el estado, no quién sos.
    raise exception 'La sesión ya está cerrada (status %)', v_status
      using errcode = '23505';
  end if;

  -- El monto es lo que se pidió, no lo que dice el cliente. No hace falta filtrar
  -- los pedidos por tenant: cuelgan de la sesión por FK compuesta, así que son
  -- del mismo restaurante que ella.
  v_amount := public.session_total(target_session_id);

  insert into public.payments (restaurant_id, table_session_id, amount, status, method)
  values (v_restaurant_id, target_session_id, v_amount, 'approved', payment_method)
  returning id into v_payment_id;

  -- Cobrado y cerrado son el mismo acto en el pago manual (la plata ya está en
  -- la caja), así que la sesión va directo a 'closed' y libera la mesa —
  -- uq_open_session_per_table solo excluye 'closed'. El estado 'paid' queda para
  -- el flujo de MP, donde el cobro se confirma antes que el cierre.
  -- El filtro por restaurant_id es redundante (ya lo validó el select de arriba):
  -- va igual porque es la única escritura de la función que podría quedar sin la
  -- pata de tenant si alguien reordena el código.
  update public.table_sessions
     set status = 'closed',
         closed_at = now()
   where id = target_session_id
     and restaurant_id = v_restaurant_id;

  insert into public.events_log (restaurant_id, table_session_id, type, payload)
  values
    (v_restaurant_id, target_session_id, 'payment_approved',
     jsonb_build_object(
       'payment_id', v_payment_id,
       'method', payment_method,
       'amount', v_amount,
       'registered_by', auth.uid()
     )),
    (v_restaurant_id, target_session_id, 'session_closed',
     jsonb_build_object('reason', 'manual_payment', 'registered_by', auth.uid()));

  return v_payment_id;
end;
$$;

-- Es SECURITY DEFINER: corre como owner y bypassa RLS, así que el grant es la
-- única puerta. Se le saca a public/anon (las default privileges del proyecto le
-- dan execute a anon) y se le da solo a authenticated. service_role no la
-- necesita: el webhook inserta directo.
revoke all on function public.register_manual_payment(uuid, text) from public, anon;
grant execute on function public.register_manual_payment(uuid, text) to authenticated;

-- ─── push_subscriptions ──────────────────────────────────────────────────────
-- Doble condición a propósito: la suscripción es del usuario Y de su tenant. Sin
-- la pata de tenant, un JWT sin claim de restaurant_id (o con el claim vaciado)
-- seguiría leyendo filas — justo lo contrario del fail-closed que pide el caso 33.
-- Coincide además con el índice (restaurant_id, user_id).
create policy push_subscriptions_self
  on public.push_subscriptions for all
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and user_id = (select auth.uid())
  )
  with check (
    restaurant_id = (select app.current_restaurant_id())
    and user_id = (select auth.uid())
  );

-- ─── events_log ───────────────────────────────────────────────────────────────
-- Solo lectura, y solo para el ADMIN del tenant (alimenta el historial de F7).
-- El waiter no lee auditoría: la tabla junta los eventos de pago de todas las
-- mesas del local, no solo las suyas, y no hay razón operativa para que un mesero
-- vea la facturación completa. La escritura es server-side: service_role o
-- funciones definer como register_manual_payment(); no hay policy de INSERT.
create policy events_log_admin_select
  on public.events_log for select
  to authenticated
  using (
    restaurant_id = (select app.current_restaurant_id())
    and (select app.is_admin())
  );

-- ─── TRUNCATE ─────────────────────────────────────────────────────────────────
-- Lo último, para que alcance a todas las tablas creadas arriba. TRUNCATE IGNORA
-- RLS: no hay policy que lo filtre, y las default privileges del proyecto lo
-- incluyen dentro del `grant all on tables`. O sea que sin este revoke, cualquier
-- usuario logueado podía vaciar la tabla de pedidos de TODA la plataforma con una
-- sola sentencia. PostgREST no expone TRUNCATE, pero el anon key contra la API de
-- SQL o cualquier cliente Postgres con esas credenciales sí llega.
-- ⚠️ Alcanza solo a las tablas que existen en este punto: toda migración que
-- agregue una tabla tiene que repetir este revoke (las default privileges del
-- proyecto le van a volver a dar TRUNCATE).
revoke truncate on all tables in schema public from anon, authenticated;
