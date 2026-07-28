-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ Test de aislamiento multi-tenant sobre RLS                                 ║
-- ║                                                                            ║
-- ║ Implementa los casos de docs/06-rls-test-cases.md. Verifica que un usuario ║
-- ║ del restaurante A no pueda leer ni escribir datos del restaurante B, que   ║
-- ║ el waiter quede acotado a sus mesas, y que anon solo vea el menú público.  ║
-- ║                                                                            ║
-- ║ Cómo correrlo: pegar TODO este bloque en el SQL Editor de Supabase después ║
-- ║ de aplicar las migraciones (y del seed, si lo corriste: convive con él).   ║
-- ║ Deja la DB intacta (hace ROLLBACK al final).                              ║
-- ║ Si alguna aserción falla, lanza una excepción con el caso que falló.       ║
-- ║ El editor corre como `postgres`, dueño de las tablas: eso equivale a       ║
-- ║ service_role (RLS no aplica al owner) y es lo que usamos para el fixture   ║
-- ║ y para las re-lecturas de verificación.                                    ║
-- ╚══════════════════════════════════════════════════════════════════════════╝

begin;

-- ══════════════════════════════════════════════════════════════════════════════
-- FIXTURE (docs/06 §"Fixture común"). Se crea como owner, así que RLS no aplica.
--
-- Mapa de UUIDs — primer grupo = tipo de entidad, letra = tenant:
--   a0000000/b0000000/c0000000  branches        a5555555/b5555555/c5555555  menu_items
--   a1111111/b1111111           tables          a6666666/b6666666           orders
--   a2222222/b2222222           table_sessions  a7777777/b7777777           order_items
--   a3333333/b3333333           usuarios        a8888888/b8888888           payments
--   a4444444/b4444444/c4444444  menu_categories a9999999/b9999999           push_subscriptions
--   aeeeeeee/beeeeeee           events_log
--
-- CONVENCIÓN DE CONTEOS: toda aserción que NO pase por RLS —el bloque de anon,
-- donde las policies del menú son cross-tenant a propósito, y el bloque del owner,
-- donde no hay RLS— filtra por los tres tenants del fixture. Si contara global,
-- el seed de desarrollo (que el README manda correr ANTES de este test) sumaría
-- sus propias filas y el test fallaría avisando de una fuga de datos que no
-- existe. Un falso positivo acá es peor que no tener el test.
--
-- NOMBRES DE CASO: dicen qué capa deniega, porque no siempre es la misma.
--   [policy]      lo frena RLS.
--   [FK]          lo frena una FK compuesta del schema (la policy dejaría pasar).
--   [sin policy]  no existe policy para ese comando: 0 filas, sin error.
--   [grant]       lo frena un privilegio de tabla/columna/función, antes de RLS.
--   [RPC]         lo frena una validación dentro de register_manual_payment.
-- ══════════════════════════════════════════════════════════════════════════════

-- Tres tenants: A y B activos (el par de aislamiento) y C suspendido (control
-- negativo del menú público, caso 26).
insert into public.restaurants (id, name, slug, subscription_status, mp_access_token, mp_public_key) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Rest A', 'rest-a-test', 'active',    'dummy-token-a', 'dummy-pub-a'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Rest B', 'rest-b-test', 'active',    'dummy-token-b', 'dummy-pub-b'),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'Rest C', 'rest-c-test', 'suspended', 'dummy-token-c', 'dummy-pub-c');

insert into public.branches (id, restaurant_id, name) values
  ('a0000000-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Sucursal A'),
  ('b0000000-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Sucursal B'),
  ('c0000000-0000-0000-0000-000000000001', 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'Sucursal C');

insert into public.tables (id, restaurant_id, branch_id, number, qr_token) values
  ('a1111111-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a0000000-0000-0000-0000-000000000001', 1, gen_random_uuid()),
  ('a1111111-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a0000000-0000-0000-0000-000000000001', 2, gen_random_uuid()),
  ('b1111111-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b0000000-0000-0000-0000-000000000001', 1, gen_random_uuid());

-- Usuarios Auth reales: users_profile.id referencia auth.users(id), así que sin
-- estas filas el fixture entero aborta con 23503 antes de la primera aserción.
-- Mismo patrón que supabase/seed/seed.sql. Emails .test → los limpia reset.sql.
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('00000000-0000-0000-0000-000000000000', 'a3333333-0000-0000-0000-000000000001',
   'authenticated', 'authenticated', 'admin-a@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"],"restaurant_id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","role":"admin"}'::jsonb,
   '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a3333333-0000-0000-0000-000000000002',
   'authenticated', 'authenticated', 'waiter-a1@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"],"restaurant_id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","role":"waiter"}'::jsonb,
   '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'a3333333-0000-0000-0000-000000000003',
   'authenticated', 'authenticated', 'waiter-a2@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"],"restaurant_id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","role":"waiter"}'::jsonb,
   '{}'::jsonb, now(), now()),
  -- Sin restaurant_id ni role en app_metadata: la canaria del caso 33.
  ('00000000-0000-0000-0000-000000000000', 'a3333333-0000-0000-0000-000000000009',
   'authenticated', 'authenticated', 'sin-claims@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"]}'::jsonb,
   '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'b3333333-0000-0000-0000-000000000001',
   'authenticated', 'authenticated', 'admin-b@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"],"restaurant_id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","role":"admin"}'::jsonb,
   '{}'::jsonb, now(), now()),
  ('00000000-0000-0000-0000-000000000000', 'b3333333-0000-0000-0000-000000000002',
   'authenticated', 'authenticated', 'waiter-b1@rls.test', 'x', now(),
   '{"provider":"email","providers":["email"],"restaurant_id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","role":"waiter"}'::jsonb,
   '{}'::jsonb, now(), now());

insert into public.users_profile (id, restaurant_id, role, display_name) values
  ('a3333333-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'admin',  'Admin A'),
  ('a3333333-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'waiter', 'Waiter A1'),
  ('a3333333-0000-0000-0000-000000000003', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'waiter', 'Waiter A2'),
  ('a3333333-0000-0000-0000-000000000009', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'waiter', 'Ghost A'),
  ('b3333333-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'admin',  'Admin B'),
  ('b3333333-0000-0000-0000-000000000002', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'waiter', 'Waiter B1');

-- waiterA1 → A-t1; waiterB1 → B-t1. waiterA2 y ghostA SIN mesas asignadas.
insert into public.waiter_tables (restaurant_id, waiter_id, table_id) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a3333333-0000-0000-0000-000000000002', 'a1111111-0000-0000-0000-000000000001'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b3333333-0000-0000-0000-000000000002', 'b1111111-0000-0000-0000-000000000001');

insert into public.table_sessions (id, restaurant_id, table_id, status) values
  ('a2222222-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1111111-0000-0000-0000-000000000001', 'open'),
  ('a2222222-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1111111-0000-0000-0000-000000000002', 'open'),
  ('b2222222-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b1111111-0000-0000-0000-000000000001', 'open');

-- Menú: 1 categoría activa + 2 ítems por tenant (uno agotado). En A hay además una
-- categoría apagada con un ítem adentro y un ítem archivado, para el caso 26.
insert into public.menu_categories (id, restaurant_id, name, sort_order, is_active) values
  ('a4444444-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Parrilla A',  1, true),
  ('a4444444-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Apagada A',   2, false),
  ('b4444444-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Parrilla B',  1, true),
  ('c4444444-0000-0000-0000-000000000001', 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'Parrilla C',  1, true);

insert into public.menu_items (id, restaurant_id, category_id, name, price, is_available, archived_at) values
  ('a5555555-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a4444444-0000-0000-0000-000000000001', 'Asado A',      500, true,  null),
  -- Agotado: el comensal SÍ lo ve, marcado como tal (F2).
  ('a5555555-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a4444444-0000-0000-0000-000000000001', 'Mollejas A',   600, false, null),
  -- En categoría apagada: el comensal no lo ve.
  ('a5555555-0000-0000-0000-000000000003', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a4444444-0000-0000-0000-000000000002', 'Oculto A',     700, true,  null),
  -- Archivado: el comensal no lo ve; el staff sí, para poder restaurarlo.
  ('a5555555-0000-0000-0000-000000000004', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a4444444-0000-0000-0000-000000000001', 'Archivado A',  800, true,  now()),
  ('b5555555-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b4444444-0000-0000-0000-000000000001', 'Asado B',      500, true,  null),
  ('b5555555-0000-0000-0000-000000000002', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b4444444-0000-0000-0000-000000000001', 'Mollejas B',   600, false, null),
  ('c5555555-0000-0000-0000-000000000001', 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'c4444444-0000-0000-0000-000000000001', 'Asado C',      500, true,  null);

insert into public.orders (id, restaurant_id, table_session_id, status) values
  ('a6666666-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a2222222-0000-0000-0000-000000000001', 'sent'),
  ('b6666666-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b2222222-0000-0000-0000-000000000001', 'sent');

-- unit_price e item_name son snapshot: el ticket no cambia si mañana el plato
-- cambia de precio o de nombre.
insert into public.order_items (id, order_id, menu_item_id, qty, unit_price, item_name) values
  ('a7777777-0000-0000-0000-000000000001', 'a6666666-0000-0000-0000-000000000001', 'a5555555-0000-0000-0000-000000000001', 2, 500, 'Asado A'),
  ('a7777777-0000-0000-0000-000000000002', 'a6666666-0000-0000-0000-000000000001', 'a5555555-0000-0000-0000-000000000002', 1, 600, 'Mollejas A'),
  ('b7777777-0000-0000-0000-000000000001', 'b6666666-0000-0000-0000-000000000001', 'b5555555-0000-0000-0000-000000000001', 1, 500, 'Asado B');

insert into public.payments (id, restaurant_id, table_session_id, amount, status, method) values
  ('a8888888-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a2222222-0000-0000-0000-000000000001', 1600, 'pending', 'cash'),
  ('b8888888-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b2222222-0000-0000-0000-000000000001',  500, 'pending', 'cash');

insert into public.push_subscriptions (id, restaurant_id, user_id, endpoint, keys_p256dh, keys_auth) values
  ('a9999999-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a3333333-0000-0000-0000-000000000002', 'https://push.test/a1', 'k', 'k'),
  ('a9999999-0000-0000-0000-000000000002', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a3333333-0000-0000-0000-000000000003', 'https://push.test/a2', 'k', 'k'),
  ('a9999999-0000-0000-0000-000000000009', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a3333333-0000-0000-0000-000000000009', 'https://push.test/a9', 'k', 'k'),
  ('b9999999-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b3333333-0000-0000-0000-000000000002', 'https://push.test/b1', 'k', 'k');

insert into public.events_log (id, restaurant_id, table_session_id, type) values
  ('aeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a2222222-0000-0000-0000-000000000001', 'session_opened'),
  ('beeeeeee-0000-0000-0000-000000000001', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b2222222-0000-0000-0000-000000000001', 'session_opened');

-- ══════════════════════════════════════════════════════════════════════════════
-- HELPERS DEL TEST
-- Viven en pg_temp: se crean como owner y se invocan también desde los roles
-- anon/authenticated (son SECURITY INVOKER, así que RLS aplica normalmente).
-- ══════════════════════════════════════════════════════════════════════════════

-- Simula el JWT que Supabase pone en request.jwt.claims. Con p_restaurant/p_role
-- en null, app_metadata queda vacío: eso es el usuario sin claims del caso 33.
create or replace function pg_temp.act_as(p_user uuid, p_restaurant uuid, p_role text)
returns void language plpgsql as $$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object(
      'sub', p_user,
      'role', 'authenticated',
      'app_metadata', json_strip_nulls(
        json_build_object('restaurant_id', p_restaurant, 'role', p_role)
      )
    )::text,
    true
  );
end;
$$;

create or replace function pg_temp.act_as_anon()
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
end;
$$;

-- Lectura: compara el resultado de un `select count(*) ...`.
create or replace function pg_temp.assert_count(p_sql text, p_expected integer, p_case text)
returns void language plpgsql as $$
declare n integer;
begin
  execute p_sql into n;
  if n is distinct from p_expected then
    raise exception 'FALLO % — devolvió %, esperado %. SQL: %', p_case, n, p_expected, p_sql;
  end if;
end;
$$;

-- Escritura que TIENE que ser rechazada. Convención de docs/06: vale como
-- denegado tanto el error explícito (42501 y compañía) como el efecto nulo.
create or replace function pg_temp.assert_denied(p_sql text, p_case text)
returns void language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n <> 0 then
    raise exception 'FALLO % — la escritura afectó % fila(s), esperado 0. SQL: %', p_case, n, p_sql;
  end if;
exception
  when insufficient_privilege or check_violation or foreign_key_violation
    or not_null_violation or unique_violation then
    return;
end;
$$;

-- Escritura que TIENE que funcionar (control positivo: sin esto, los negativos
-- no prueban nada — podrían estar fallando por otra razón).
create or replace function pg_temp.assert_writes(p_sql text, p_expected integer, p_case text)
returns void language plpgsql as $$
declare n integer;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n <> p_expected then
    raise exception 'FALLO % — afectó % fila(s), esperado %. SQL: %', p_case, n, p_expected, p_sql;
  end if;
end;
$$;

-- Para las RPC: tienen que fallar con una excepción (cualquiera). Una función que
-- "no hace nada y devuelve null" no cuenta como denegada.
-- Bloque anidado a propósito: el handler atrapa raise_exception (P0001), que es
-- justo el código con el que este helper reporta sus propias fallas. Sin anidar,
-- se comería su propio mensaje y el test pasaría siempre.
create or replace function pg_temp.assert_raises(p_sql text, p_case text)
returns void language plpgsql as $$
declare
  fallo boolean := true;
begin
  begin
    execute p_sql;
  exception
    when raise_exception or insufficient_privilege or invalid_parameter_value
      or check_violation or foreign_key_violation or unique_violation then
      fallo := false;
  end;
  if fallo then
    raise exception 'FALLO % — se esperaba una excepción y la llamada pasó. SQL: %', p_case, p_sql;
  end if;
end;
$$;

-- Para lo que tiene que morir por privilegios de columna/tabla, no por RLS.
create or replace function pg_temp.assert_privilege_error(p_sql text, p_case text)
returns void language plpgsql as $$
begin
  execute p_sql;
  raise exception 'FALLO % — se esperaba error de privilegios y la query pasó. SQL: %', p_case, p_sql;
exception
  when insufficient_privilege then
    return;
end;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- BLOQUE 1 — Metadatos (casos 1 y 2). Corre como owner.
-- ══════════════════════════════════════════════════════════════════════════════
do $$
declare
  faltantes text;
begin
  -- CASO 1 — RLS activo en TODAS las tablas de public (lista blanca: si aparece
  -- una tabla nueva sin RLS, esto la caza).
  select string_agg(tablename, ', ') into faltantes
  from pg_tables where schemaname = 'public' and rowsecurity = false;
  if faltantes is not null then
    raise exception 'FALLO CASO 1 — tablas sin RLS: %', faltantes;
  end if;

  perform pg_temp.assert_count($q$
    select count(*) from pg_tables
    where schemaname = 'public' and rowsecurity = true
      and tablename in ('restaurants','branches','users_profile','tables','waiter_tables',
                        'table_sessions','menu_categories','menu_items','orders','order_items',
                        'payments','push_subscriptions','events_log')
  $q$, 13, 'CASO 1 (las 13 tablas del modelo con RLS)');

  -- CASO 2 — Ninguna policy universal permisiva para anon/authenticated.
  perform pg_temp.assert_count($q$
    select count(*) from pg_policies
    where schemaname = 'public'
      and roles && array['anon','authenticated']::name[]
      and (qual = 'true' or with_check = 'true')
  $q$, 0, 'CASO 2 (policies USING (true))');

  -- Guardarraíl de los secretos de restaurants. Antes esto asertaba que la tabla
  -- NO tuviera policy de SELECT, y esa premisa era falsa por partida doble: sin
  -- policy de SELECT el UPDATE de branding afectaba 0 filas en silencio (las
  -- policies de SELECT aplican también al WHERE de un UPDATE), y además la
  -- ausencia de policy nunca fue lo que protegía el token. Lo que lo protege es
  -- el GRANT de columnas: la policy decide QUÉ FILAS, el grant decide QUÉ
  -- COLUMNAS. Así que el guardarraíl correcto es sobre el grant.
  -- Casts explícitos: has_column_privilege está sobrecargada (name/oid, text/smallint)
  -- y sin ellos la llamada queda ambigua.
  select string_agg(format('%s:%s', rol, col), ', ') into faltantes
  from unnest(array['anon', 'authenticated']) as rol,
       unnest(array['mp_access_token', 'mp_public_key', 'subscription_status']) as col
  where has_column_privilege(rol::name, 'public.restaurants'::text, col::text, 'SELECT'::text);
  if faltantes is not null then
    raise exception 'FALLO CASO 6 — columnas sensibles de restaurants legibles por un rol cliente: %',
      faltantes;
  end if;

  -- Y la policy de SELECT que sí existe tiene que estar scopeada por tenant y ser
  -- solo para staff: el comensal llega al branding por get_restaurant_by_slug().
  perform pg_temp.assert_count($q$
    select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'restaurants'
      and roles && array['anon']::name[]
  $q$, 0, 'CASO 6 (restaurants no tiene ninguna policy para anon)');

  -- El branding público sale por función, no por vista: una vista se puede listar
  -- entera y eso expone la cartera de clientes de la plataforma.
  perform pg_temp.assert_count($q$
    select count(*) from information_schema.views
    where table_schema = 'public' and table_name = 'restaurant_public'
  $q$, 0, 'CASO 6 (la vista restaurant_public no debería existir más)');

  -- Y la función devuelve solo branding: ni mp_*, ni subscription_status.
  perform pg_temp.assert_count($q$
    select count(*)
    from pg_proc p, unnest(p.proargnames) as arg
    where p.oid = 'public.get_restaurant_by_slug(text)'::regprocedure
      and arg not in ('target_slug', 'id', 'name', 'slug', 'logo_url', 'primary_color')
  $q$, 0, 'CASO 6 (get_restaurant_by_slug devuelve columnas de más)');

  -- El pago manual va por RPC security definer (docs/06:11-13). Si alguna vez
  -- reaparece una policy de INSERT sobre payments, el monto vuelve a ser algo que
  -- declara el cliente: que falle acá.
  perform pg_temp.assert_count($q$
    select count(*) from pg_policies
    where schemaname = 'public' and tablename = 'payments'
      and cmd in ('INSERT', 'UPDATE', 'DELETE', 'ALL')
  $q$, 0, 'CASO 16 (payments no tiene policies de escritura)');

  raise notice 'OK — bloque 1 (metadatos).';
end;
$$;

-- ══════════════════════════════════════════════════════════════════════════════
-- BLOQUE 2 — Staff (rol authenticated). adminA, waiterA1, waiterA2 y el usuario
-- sin claims. A partir de acá RLS aplica de verdad.
-- ══════════════════════════════════════════════════════════════════════════════
set local role authenticated;

do $$
declare
  r       record;
  t       text;
  n       integer;
  v_pago_1 uuid;
  v_pago_2 uuid;
begin
  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 3 — Control positivo: adminA ve lo suyo (si esto da 0, los negativos
  -- de abajo no prueban nada).
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.act_as(
    'a3333333-0000-0000-0000-000000000001',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'admin');

  for r in select * from (values
      ('branches', 1), ('users_profile', 4), ('tables', 2), ('waiter_tables', 1),
      ('table_sessions', 2), ('menu_categories', 2), ('menu_items', 4),
      ('orders', 1), ('order_items', 2), ('payments', 1), ('events_log', 1)
    ) as v(tbl, expected)
  loop
    execute format('select count(*) from public.%I', r.tbl) into n;
    if n <> r.expected then
      raise exception 'FALLO CASO 3 — adminA ve % fila(s) en %, esperado % (solo datos de A)',
        n, r.tbl, r.expected;
    end if;
  end loop;

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 5/6 — restaurants: lectura del branding propio y nada más, con update
  -- de branding acotado a la fila propia.
  -- ════════════════════════════════════════════════════════════════════════════
  -- adminA ve UNA fila: la suya. Ni la de B ni la de C (ni las del seed de dev,
  -- por eso este conteo puede ir sin filtro).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants $q$,
    1, 'CASO 5 (adminA lee exactamente su propia fila de restaurants)');

  -- Y lee las 5 columnas de branding, que son las únicas otorgadas por el grant.
  perform pg_temp.assert_count(
    $q$ select count(*) from (
          select id, name, slug, logo_url, primary_color from public.restaurants
        ) s $q$,
    1, 'CASO 5 (adminA lee las 5 columnas de branding de su restaurante)');

  -- La fila de B no existe para adminA, ni con el id en la mano.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants
        where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 5 [policy] (adminA lee la fila de restaurants de B)');

  -- Las credenciales MP no son legibles ni con select directo ni con select *,
  -- ni siquiera sobre la fila propia y siendo el admin dueño: eso lo corta el
  -- grant de columnas, una capa antes que RLS. La policy de SELECT de arriba no
  -- cambia nada de esto.
  perform pg_temp.assert_privilege_error(
    $q$ select mp_access_token from public.restaurants limit 1 $q$,
    'CASO 6 [grant] (mp_access_token)');
  perform pg_temp.assert_privilege_error(
    $q$ select mp_public_key from public.restaurants
        where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    'CASO 6 [grant] (mp_public_key de la fila propia)');
  perform pg_temp.assert_privilege_error(
    $q$ select subscription_status from public.restaurants limit 1 $q$,
    'CASO 6 [grant] (subscription_status es info comercial de la plataforma)');
  perform pg_temp.assert_privilege_error(
    $q$ select * from public.restaurants limit 1 $q$,
    'CASO 6 [grant] (select * trae columnas mp_*)');

  -- El UPDATE de branding funciona. Necesita las DOS capas: el grant de columnas
  -- (sin él, 42501) y la policy de SELECT (sin ella, el `where id = ...` no
  -- matchea ninguna fila visible y el update afecta 0 filas sin error alguno —
  -- exactamente el bug que este caso destapó contra un Supabase real).
  perform pg_temp.assert_writes(
    $q$ update public.restaurants set logo_url = 'https://cdn.test/logo-a.png'
        where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    1, 'CASO 5 (adminA actualiza su branding)');

  -- Y relee lo que acaba de guardar (esto es lo que habilita el `.select(...)`
  -- con columnas explícitas después del PATCH en el panel).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants
        where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
          and logo_url = 'https://cdn.test/logo-a.png' $q$,
    1, 'CASO 5 (adminA relee el branding que acaba de guardar)');

  perform pg_temp.assert_denied(
    $q$ update public.restaurants set logo_url = 'hackeado'
        where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    'CASO 5 [policy] (adminA actualiza branding de B)');

  perform pg_temp.assert_denied(
    $q$ insert into public.restaurants (name, slug) values ('Rest Trucho', 'trucho-test') $q$,
    'CASO 5 [sin policy] (alta de restaurante desde el cliente)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 7 — branches
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_denied(
    $q$ insert into public.branches (restaurant_id, name)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Sucursal trucha') $q$,
    'CASO 7 [policy] (branch en el tenant B)');
  perform pg_temp.assert_denied(
    $q$ delete from public.branches where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    'CASO 7 [policy] (borrar branch de B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 8 — users_profile
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_denied(
    $q$ update public.users_profile set display_name = 'hackeado'
        where id = 'b3333333-0000-0000-0000-000000000001' $q$,
    'CASO 8 [policy] (editar el perfil del admin de B)');
  perform pg_temp.assert_denied(
    $q$ delete from public.users_profile where id = 'b3333333-0000-0000-0000-000000000002' $q$,
    'CASO 8 [policy] (borrar el waiter de B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 9 — tables (incluye el qr_token, que es la llave de la mesa)
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.tables
        where id = 'b1111111-0000-0000-0000-000000000001' $q$,
    0, 'CASO 9 (adminA lee la mesa de B por id)');
  perform pg_temp.assert_denied(
    $q$ update public.tables set is_active = false
        where id = 'b1111111-0000-0000-0000-000000000001' $q$,
    'CASO 9 [policy] (desactivar la mesa de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.tables (restaurant_id, number)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 99) $q$,
    'CASO 9 [policy] (crear mesa en el tenant B)');
  -- FK compuesta: una mesa de A no puede colgar de la sucursal de B.
  perform pg_temp.assert_denied(
    $q$ insert into public.tables (restaurant_id, branch_id, number)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'b0000000-0000-0000-0000-000000000001', 98) $q$,
    'CASO 9 [FK] (mesa de A en la sucursal de B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 10 — waiter_tables. Este es el que caza el bug de la policy permisiva:
  -- si waiter_tables_self_select no filtra por tenant, se OR-ea con la del admin
  -- y devuelve las asignaciones de TODOS los restaurantes.
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.waiter_tables $q$,
    1, 'CASO 10 (adminA ve solo las asignaciones de A)');

  -- Ambas patas tienen que ser del tenant que escribe (FK compuesta).
  perform pg_temp.assert_denied(
    $q$ insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a3333333-0000-0000-0000-000000000002',
                'b1111111-0000-0000-0000-000000000001') $q$,
    'CASO 10 [FK] (waiterA1 asignado a la mesa de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'b3333333-0000-0000-0000-000000000002',
                'a1111111-0000-0000-0000-000000000001') $q$,
    'CASO 10 [FK] (waiterB1 asignado a una mesa de A)');
  perform pg_temp.assert_denied(
    $q$ insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                'b3333333-0000-0000-0000-000000000002',
                'b1111111-0000-0000-0000-000000000001') $q$,
    'CASO 10 [policy] (asignación enteramente dentro de B)');
  perform pg_temp.assert_denied(
    $q$ delete from public.waiter_tables
        where table_id = 'b1111111-0000-0000-0000-000000000001' $q$,
    'CASO 10 [policy] (borrar la asignación de B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 11 — table_sessions
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 11 (adminA ve sesiones de B)');
  perform pg_temp.assert_denied(
    $q$ update public.table_sessions set status = 'paid'
        where id = 'b2222222-0000-0000-0000-000000000001' $q$,
    'CASO 11 [policy] (cerrar la sesión de B)');
  perform pg_temp.assert_denied(
    $q$ delete from public.table_sessions where id = 'b2222222-0000-0000-0000-000000000001' $q$,
    'CASO 11 [sin policy] (borrar la sesión de B)');
  -- Ni siquiera las propias: el historial de F7 y los totales del día cuelgan de
  -- estas filas. Cerrar una mesa es un UPDATE de status, nunca un DELETE.
  perform pg_temp.assert_denied(
    $q$ delete from public.table_sessions
        where id = 'a2222222-0000-0000-0000-000000000002' $q$,
    'CASO 11 [sin policy] (adminA borra una sesión propia)');
  perform pg_temp.assert_denied(
    $q$ insert into public.table_sessions (restaurant_id, table_id)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'b1111111-0000-0000-0000-000000000001') $q$,
    'CASO 11 [policy] (abrir sesión en el tenant B)');
  -- El caso feo: restaurant_id propio + mesa ajena. Sin FK compuesta pasaba, y
  -- por el índice uq_open_session_per_table dejaba la mesa de B bloqueada para
  -- siempre, con B sin poder ver la fila para destrabarla.
  perform pg_temp.assert_denied(
    $q$ insert into public.table_sessions (restaurant_id, table_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'b1111111-0000-0000-0000-000000000001') $q$,
    'CASO 11 [FK] (sesión de A sobre la mesa de B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 12/13 — menú
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_denied(
    $q$ update public.menu_items set price = 1
        where id = 'b5555555-0000-0000-0000-000000000001' $q$,
    'CASO 13 [policy] (cambiar el precio de un ítem de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.menu_categories (restaurant_id, name)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'Categoría trucha') $q$,
    'CASO 12 [policy] (categoría en el tenant B)');
  -- FK compuesta: un ítem de A no puede colgar de una categoría de B.
  perform pg_temp.assert_denied(
    $q$ insert into public.menu_items (restaurant_id, category_id, name, price)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'b4444444-0000-0000-0000-000000000001', 'Infiltrado', 100) $q$,
    'CASO 13 [FK] (ítem de A en una categoría de B)');

  -- El ABM archiva y no borra: no hay policy de DELETE sobre menu_items para
  -- nadie (además de producto, evita el seq scan sobre order_items que dispara
  -- la FK restrict sin índice).
  perform pg_temp.assert_denied(
    $q$ delete from public.menu_items
        where id = 'a5555555-0000-0000-0000-000000000001' $q$,
    'CASO 13 [sin policy] (adminA borra un plato propio)');
  -- Archivar sí: es un UPDATE. Va sobre el ítem de la categoría apagada, que ya
  -- era invisible para anon, para no mover los conteos del bloque de anon.
  perform pg_temp.assert_writes(
    $q$ update public.menu_items set archived_at = now()
        where id = 'a5555555-0000-0000-0000-000000000003' $q$,
    1, 'CASO 13 (adminA archiva un plato propio)');
  -- Y el staff sigue viendo lo archivado (el ABM lo necesita para restaurarlo).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items where archived_at is not null $q$,
    2, 'CASO 13 (adminA ve los platos archivados: el del fixture + el que archivó)');
  -- Las categorías siguen el mismo criterio: se archivan con is_active = false.
  perform pg_temp.assert_denied(
    $q$ delete from public.menu_categories
        where id = 'a4444444-0000-0000-0000-000000000002' $q$,
    'CASO 12 [sin policy] (adminA borra una categoría propia)');
  perform pg_temp.assert_writes(
    $q$ update public.menu_categories set is_active = false
        where id = 'a4444444-0000-0000-0000-000000000001' $q$,
    1, 'CASO 12 (adminA archiva una categoría propia)');
  -- Y la restaura, para dejar el fixture como estaba: si la dejáramos apagada,
  -- el bloque de anon contaría distinto y el motivo sería invisible.
  perform pg_temp.assert_writes(
    $q$ update public.menu_categories set is_active = true
        where id = 'a4444444-0000-0000-0000-000000000001' $q$,
    1, 'CASO 12 (adminA restaura una categoría archivada)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 14 — orders
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.orders
        where id = 'b6666666-0000-0000-0000-000000000001' $q$,
    0, 'CASO 14 (adminA lee la order de B por id)');
  perform pg_temp.assert_denied(
    $q$ update public.orders set status = 'cancelled'
        where id = 'b6666666-0000-0000-0000-000000000001' $q$,
    'CASO 14 [policy] (cancelar la order de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.orders (restaurant_id, table_session_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'b2222222-0000-0000-0000-000000000001') $q$,
    'CASO 14 [sin policy] (order de A contra la sesión de B)');
  perform pg_temp.assert_denied(
    $q$ delete from public.orders where id = 'b6666666-0000-0000-0000-000000000001' $q$,
    'CASO 14 [sin policy] (borrar la order de B)');
  -- El staff sí avanza el estado de sus propios pedidos.
  perform pg_temp.assert_writes(
    $q$ update public.orders set status = 'preparing'
        where id = 'a6666666-0000-0000-0000-000000000001' $q$,
    1, 'CASO 14 (adminA avanza su propia order)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 15 — order_items (aislamiento vía join con orders)
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.order_items
        where order_id = 'b6666666-0000-0000-0000-000000000001' $q$,
    0, 'CASO 15 (adminA lee order_items de B filtrando por order_id)');
  perform pg_temp.assert_denied(
    $q$ insert into public.order_items (order_id, menu_item_id, qty, unit_price)
        values ('b6666666-0000-0000-0000-000000000001',
                'b5555555-0000-0000-0000-000000000001', 1, 500) $q$,
    'CASO 15 [sin policy] (agregar un ítem a la order de B)');
  perform pg_temp.assert_denied(
    $q$ update public.order_items set qty = 99
        where id = 'b7777777-0000-0000-0000-000000000001' $q$,
    'CASO 15 [sin policy] (editar un order_item de B)');
  -- Nota: order_items no tiene policy de INSERT para nadie — el alta la hace la
  -- Edge Function de pedidos con service_role. Ver el resumen de db-architect
  -- sobre el sub-caso "menu_item de B en una order de A".

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 16 — payments (plata)
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 16 (adminA ve payments de B)');
  -- El agujero: restaurant_id propio + sesión ajena. Le corrompe la caja a B.
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'b2222222-0000-0000-0000-000000000001', 999, 'cash') $q$,
    'CASO 16 [sin policy] (pago de A contra la sesión de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                'b2222222-0000-0000-0000-000000000001', 999, 'cash') $q$,
    'CASO 16 [sin policy] (pago enteramente dentro de B)');
  -- Dentro del propio tenant: `payments` ya no tiene NINGUNA policy de INSERT.
  -- Ni siquiera un pago propio, en pending y en efectivo, entra por la tabla.
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method, status)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a2222222-0000-0000-0000-000000000001', 1600, 'cash', 'pending') $q$,
    'CASO 16 [sin policy] (INSERT directo de un pago manual propio)');
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method, status)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a2222222-0000-0000-0000-000000000001', 100, 'cash', 'approved') $q$,
    'CASO 16 [sin policy] (INSERT directo de un pago propio ya aprobado)');
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a2222222-0000-0000-0000-000000000001', 100, 'mp') $q$,
    'CASO 16 [sin policy] (INSERT directo con method=mp)');
  -- Registro inmutable desde el cliente.
  perform pg_temp.assert_denied(
    $q$ update public.payments set status = 'approved'
        where id = 'a8888888-0000-0000-0000-000000000001' $q$,
    'CASO 16 [sin policy] (aprobar un payment propio con UPDATE)');
  perform pg_temp.assert_denied(
    $q$ delete from public.payments where id = 'a8888888-0000-0000-0000-000000000001' $q$,
    'CASO 16 [sin policy] (borrar un payment propio)');

  -- La RPC es el único camino del cliente, y valida tenant + método antes de
  -- tocar nada. El control positivo va en la sección del waiter (más abajo),
  -- para ejercitar el camino de "mesa asignada", que es el más restrictivo.
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'b2222222-0000-0000-0000-000000000001', 'cash') $q$,
    'CASO 16 [RPC] (RPC de pago manual sobre la sesión de B)');
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          '00000000-0000-0000-0000-0000000000ff', 'cash') $q$,
    'CASO 16 [RPC] (RPC sobre una sesión inexistente)');
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000001', 'mp') $q$,
    'CASO 16 [RPC] (RPC con method=mp)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 17 — push_subscriptions (aislamiento por usuario, no solo por tenant)
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.push_subscriptions $q$,
    0, 'CASO 17 (adminA ve suscripciones ajenas)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 18 — events_log inmutable
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_count(
    $q$ select count(*) from public.events_log
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 18 (adminA ve eventos de B)');
  perform pg_temp.assert_denied(
    $q$ insert into public.events_log (restaurant_id, type)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'payment_approved') $q$,
    'CASO 18 [sin policy] (escribir auditoría desde el cliente)');
  perform pg_temp.assert_denied(
    $q$ delete from public.events_log where id = 'aeeeeeee-0000-0000-0000-000000000001' $q$,
    'CASO 18 [sin policy] (borrar auditoría propia)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 30/32 — escalación de privilegios y WITH CHECK en UPDATE.
  -- Hasta ahora solo se probaba INSERT: el `using`/`with check` de las policies
  -- `for all` no lo ejercitaba ninguna aserción.
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.assert_denied(
    $q$ update public.users_profile set restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        where id = 'a3333333-0000-0000-0000-000000000001' $q$,
    'CASO 30 [policy] (adminA se muda al tenant B)');
  perform pg_temp.assert_denied(
    $q$ update public.tables set restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        where id = 'a1111111-0000-0000-0000-000000000002' $q$,
    'CASO 32 [policy] (mover una mesa propia al tenant B)');
  perform pg_temp.assert_denied(
    $q$ update public.branches set restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        where id = 'a0000000-0000-0000-0000-000000000001' $q$,
    'CASO 32 [policy] (mover una sucursal propia al tenant B)');
  perform pg_temp.assert_denied(
    $q$ update public.menu_categories set restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        where id = 'a4444444-0000-0000-0000-000000000001' $q$,
    'CASO 32 [policy] (mover una categoría propia al tenant B)');
  perform pg_temp.assert_denied(
    $q$ update public.table_sessions set restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
        where id = 'a2222222-0000-0000-0000-000000000002' $q$,
    'CASO 32 [policy] (mover una sesión propia al tenant B)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASOS 19 a 23 — rol waiter
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.act_as(
    'a3333333-0000-0000-0000-000000000002',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'waiter');

  -- 19: solo sus mesas. sA1 sí, sA2 no (mismo tenant, mesa no asignada).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions $q$,
    1, 'CASO 19 (waiterA1 ve sesiones de mesas no asignadas)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.orders $q$,
    1, 'CASO 19 (waiterA1 ve orders de su mesa)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.order_items $q$,
    2, 'CASO 19 (waiterA1 ve los ítems de la order de su mesa)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.tables $q$,
    1, 'CASO 19 (waiterA1 ve mesas no asignadas)');

  -- 20: opera su mesa.
  perform pg_temp.assert_writes(
    $q$ update public.orders set status = 'delivered'
        where id = 'a6666666-0000-0000-0000-000000000001' $q$,
    1, 'CASO 20 (waiterA1 avanza la order de su mesa)');

  -- 21: no se autoasigna mesas.
  perform pg_temp.assert_denied(
    $q$ insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a3333333-0000-0000-0000-000000000002',
                'a1111111-0000-0000-0000-000000000002') $q$,
    'CASO 21 [policy] (waiterA1 se autoasigna la mesa 2)');
  perform pg_temp.assert_denied(
    $q$ delete from public.waiter_tables
        where waiter_id = 'a3333333-0000-0000-0000-000000000002' $q$,
    'CASO 21 [policy] (waiterA1 se desasigna solo)');

  -- 22: no hace ABM, pero sí lee su menú completo.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items $q$,
    4, 'CASO 22 (waiterA1 lee el menú propio, incluido lo apagado y lo archivado)');
  perform pg_temp.assert_denied(
    $q$ insert into public.menu_items (restaurant_id, category_id, name, price)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a4444444-0000-0000-0000-000000000001', 'Alta trucha', 100) $q$,
    'CASO 22 [policy] (waiterA1 crea un ítem de menú)');
  perform pg_temp.assert_denied(
    $q$ update public.menu_items set price = 1
        where id = 'a5555555-0000-0000-0000-000000000001' $q$,
    'CASO 22 [policy] (waiterA1 cambia precios)');
  perform pg_temp.assert_denied(
    $q$ insert into public.tables (restaurant_id, number)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 77) $q$,
    'CASO 22 [policy] (waiterA1 crea una mesa)');
  -- Sucursales: el mozo las lee (la mesa muestra a cuál pertenece) pero no las
  -- toca. Este es el hueco que dejaba una policy `for all` sin is_admin(): con
  -- ella, un mozo borraba las sucursales del local y, por el `on delete set null`
  -- de tables → branches, dejaba todas las mesas sin sucursal.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.branches $q$,
    1, 'CASO 22 (waiterA1 no puede leer la sucursal de su local)');
  perform pg_temp.assert_denied(
    $q$ delete from public.branches
        where id = 'a0000000-0000-0000-0000-000000000001' $q$,
    'CASO 22 [policy] (waiterA1 borra la sucursal del local)');
  perform pg_temp.assert_denied(
    $q$ update public.branches set name = 'Sucursal del mozo'
        where id = 'a0000000-0000-0000-0000-000000000001' $q$,
    'CASO 22 [policy] (waiterA1 renombra la sucursal)');
  perform pg_temp.assert_denied(
    $q$ insert into public.branches (restaurant_id, name)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'Sucursal trucha') $q$,
    'CASO 22 [policy] (waiterA1 crea una sucursal)');
  perform pg_temp.assert_denied(
    $q$ update public.users_profile set role = 'admin'
        where id = 'a3333333-0000-0000-0000-000000000002' $q$,
    'CASO 30 [policy] (waiterA1 se asciende a admin)');
  -- El branding lo LEE cualquier staff del tenant (el header del panel muestra
  -- nombre y logo del local), pero solo el admin lo edita. Leerlo no expone nada:
  -- las columnas sensibles no están en el grant, para ningún rol cliente.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants $q$,
    1, 'CASO 22 (waiterA1 lee el branding de su propio local)');
  perform pg_temp.assert_privilege_error(
    $q$ select mp_access_token from public.restaurants limit 1 $q$,
    'CASO 22 [grant] (waiterA1 lee el token de MP)');
  perform pg_temp.assert_denied(
    $q$ update public.restaurants set logo_url = 'hackeado'
        where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    'CASO 22 [policy] (waiterA1 cambia el branding)');

  -- 17: cada quien con sus suscripciones push, incluso dentro del mismo tenant.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.push_subscriptions $q$,
    1, 'CASO 17 (waiterA1 ve suscripciones que no son suyas)');
  perform pg_temp.assert_denied(
    $q$ update public.push_subscriptions set endpoint = 'https://push.test/robado'
        where id = 'a9999999-0000-0000-0000-000000000002' $q$,
    'CASO 17 [policy] (waiterA1 toca la suscripción de waiterA2)');
  perform pg_temp.assert_denied(
    $q$ delete from public.push_subscriptions
        where id = 'b9999999-0000-0000-0000-000000000001' $q$,
    'CASO 17 [policy] (waiterA1 borra la suscripción de waiterB1)');

  -- 23: waiter cross-tenant.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 23 (waiterA1 ve el menú de B)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.users_profile
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    0, 'CASO 23 (waiterA1 ve el staff de B)');

  -- 18: la auditoría es del admin. El waiter no la lee ni siquiera de su mesa:
  -- events_log junta los pagos de todo el local.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.events_log $q$,
    0, 'CASO 18 (waiterA1 lee la auditoría del local)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 16 (RPC) — pago manual: el camino feliz y sus bordes.
  -- ════════════════════════════════════════════════════════════════════════════
  -- Mesa no asignada: falla aunque la sesión sea del propio tenant.
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000002', 'cash') $q$,
    'CASO 16 [RPC] (waiterA1 sobre sA2, mesa que no tiene asignada)');

  -- El total sale de la MISMA función que usa la RPC, así que lo que el mozo ve
  -- en pantalla y lo que se cobra no se pueden separar: 2×500 + 1×600 = 1600.
  -- session_total es SECURITY INVOKER: waiterA1 obtiene número porque ya podía
  -- ver esos pedidos.
  if public.session_total('a2222222-0000-0000-0000-000000000001') <> 1600 then
    raise exception 'FALLO CASO 16 — session_total(sA1) dio %, esperado 1600',
      public.session_total('a2222222-0000-0000-0000-000000000001');
  end if;

  -- Camino feliz: waiterA1 cobra sA1, que sí es su mesa.
  v_pago_1 := public.register_manual_payment(
    'a2222222-0000-0000-0000-000000000001', 'cash');
  if v_pago_1 is null then
    raise exception 'FALLO CASO 16 [RPC] — cobrar la propia mesa no devolvió payment_id';
  end if;

  -- Retry: el mozo toca dos veces, o se le corta el wifi y reintenta. Tiene que
  -- devolver EL MISMO pago: ni cobrar de nuevo, ni un error rojo por algo que ya
  -- salió bien. El bloque 4 confirma que payments no creció.
  v_pago_2 := public.register_manual_payment(
    'a2222222-0000-0000-0000-000000000001', 'cash');
  if v_pago_2 is distinct from v_pago_1 then
    raise exception 'FALLO CASO 16 [RPC] — el retry devolvió % y el original era % (doble cobro)',
      v_pago_2, v_pago_1;
  end if;

  -- El waiter sí ve el pago que registró (control positivo de payments_select).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments $q$,
    2, 'CASO 16 (waiterA1 ve los pagos de su sesión: el del fixture + el suyo)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 20b — waiterA2 no tiene mesas: no ve ni opera nada de sesiones.
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.act_as(
    'a3333333-0000-0000-0000-000000000003',
    'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'waiter');

  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions $q$,
    0, 'CASO 20 (waiterA2 sin mesas ve sesiones)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.orders $q$,
    0, 'CASO 20 (waiterA2 sin mesas ve orders)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments $q$,
    0, 'CASO 20 (waiterA2 sin mesas ve payments)');
  perform pg_temp.assert_denied(
    $q$ update public.orders set status = 'cancelled'
        where id = 'a6666666-0000-0000-0000-000000000001' $q$,
    'CASO 20 [policy] (waiterA2 opera la order de una mesa ajena)');
  -- Sin mesas asignadas tampoco puede cobrar ninguna (sA2 sigue abierta).
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000002', 'cash') $q$,
    'CASO 16 [RPC] (RPC de waiterA2, que no tiene mesas asignadas)');
  -- Pero sigue siendo staff del tenant: ve el menú y a sus compañeros.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.users_profile $q$,
    4, 'CASO 20 (waiterA2 no ve a su propio equipo)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASOS 3 y 23 (espejo) — las mismas pruebas desde el OTRO tenant.
  -- Todo lo de arriba mira en una sola dirección (A no ve a B). Una policy
  -- asimétrica —por ejemplo una que compare contra un id fijo, o un `or` de más
  -- que solo favorezca a un lado— pasaría inadvertida. Por eso adminB y waiterB1
  -- existen en el fixture: para recorrer el camino de vuelta.
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.act_as(
    'b3333333-0000-0000-0000-000000000001',
    'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'admin');

  for r in select * from (values
      ('branches', 1), ('users_profile', 2), ('tables', 1), ('waiter_tables', 1),
      ('table_sessions', 1), ('menu_categories', 1), ('menu_items', 2),
      ('orders', 1), ('order_items', 1), ('payments', 1), ('events_log', 1)
    ) as v(tbl, expected)
  loop
    execute format('select count(*) from public.%I', r.tbl) into n;
    if n <> r.expected then
      raise exception 'FALLO CASO 3 (espejo) — adminB ve % fila(s) en %, esperado % (solo datos de B)',
        n, r.tbl, r.expected;
    end if;
  end loop;

  -- Y no ve NADA de A, ni con el id en la mano.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where restaurant_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    0, 'CASO 23 (espejo: adminB ve el menú de A)');
  -- restaurants incluido: adminB lee su propia fila y ninguna otra. El logo que
  -- adminA acaba de guardar no se le tiene que aparecer por ningún lado.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants $q$,
    1, 'CASO 23 (espejo: adminB lee exactamente su propia fila de restaurants)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants
        where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    0, 'CASO 23 [policy] (espejo: adminB ve la fila de restaurants de A)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.restaurants
        where logo_url = 'https://cdn.test/logo-a.png' $q$,
    0, 'CASO 23 [policy] (espejo: adminB ve el branding que guardó adminA)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions
        where id = 'a2222222-0000-0000-0000-000000000002' $q$,
    0, 'CASO 23 (espejo: adminB ve una sesión de A)');
  perform pg_temp.assert_denied(
    $q$ update public.tables set is_active = false
        where id = 'a1111111-0000-0000-0000-000000000001' $q$,
    'CASO 23 [policy] (espejo: adminB desactiva una mesa de A)');
  perform pg_temp.assert_denied(
    $q$ update public.menu_items set price = 1
        where id = 'a5555555-0000-0000-0000-000000000001' $q$,
    'CASO 23 [policy] (espejo: adminB cambia el precio de un ítem de A)');
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000002', 'cash') $q$,
    'CASO 23 [RPC] (espejo: adminB cobra una mesa de A)');

  -- waiterB1: mismo recorte que waiterA1, del otro lado.
  perform pg_temp.act_as(
    'b3333333-0000-0000-0000-000000000002',
    'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'waiter');

  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions $q$,
    1, 'CASO 19 (espejo: waiterB1 ve las sesiones de su mesa)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.push_subscriptions $q$,
    1, 'CASO 17 (espejo: waiterB1 ve solo su suscripción)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.events_log $q$,
    0, 'CASO 18 (espejo: waiterB1 lee la auditoría)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.orders
        where restaurant_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    0, 'CASO 23 (espejo: waiterB1 ve pedidos de A)');
  perform pg_temp.assert_denied(
    $q$ insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
        values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                'b3333333-0000-0000-0000-000000000002',
                'a1111111-0000-0000-0000-000000000002') $q$,
    'CASO 23 [policy] (espejo: waiterB1 se asigna una mesa de A)');

  -- ════════════════════════════════════════════════════════════════════════════
  -- CASO 33 — Fail-closed. Usuario Auth real, sin restaurant_id ni role en
  -- app_metadata: 0 filas en las 13 tablas. Claim ausente ≠ comodín. Es la
  -- canaria del patrón (select app.current_restaurant_id()): si alguna policy
  -- alguna vez compara contra algo que no sea el claim, revienta acá.
  -- ════════════════════════════════════════════════════════════════════════════
  perform pg_temp.act_as('a3333333-0000-0000-0000-000000000009', null::uuid, null::text);

  foreach t in array array[
    'restaurants','branches','users_profile','tables','waiter_tables','table_sessions',
    'menu_categories','menu_items','orders','order_items','payments',
    'push_subscriptions','events_log'
  ] loop
    execute format('select count(*) from public.%I', t) into n;
    if n <> 0 then
      raise exception 'FALLO CASO 33 — usuario sin claims ve % fila(s) en % (esperado 0)', n, t;
    end if;
  end loop;

  -- Y tampoco escribe (ni siquiera su propia suscripción push).
  perform pg_temp.assert_denied(
    $q$ insert into public.push_subscriptions (restaurant_id, user_id, endpoint, keys_p256dh, keys_auth)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a3333333-0000-0000-0000-000000000009', 'https://push.test/ghost', 'k', 'k') $q$,
    'CASO 33 [policy] (usuario sin claims inserta una suscripción)');
  -- La RPC tiene grant para todo `authenticated`: su primera línea de defensa es
  -- justamente que sin claim de tenant no hace nada.
  perform pg_temp.assert_raises(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000002', 'cash') $q$,
    'CASO 33 [RPC] (usuario sin claims ejecuta la RPC de pago manual)');

  raise notice 'OK — bloque 2 (staff: adminA, waiterA1, waiterA2, sin claims).';
end;
$$;

reset role;

-- ══════════════════════════════════════════════════════════════════════════════
-- BLOQUE 3 — anon (comensal sin sesión). Casos 24, 25 y 26.
-- ══════════════════════════════════════════════════════════════════════════════
set local role anon;

do $$
declare
  t text;
  n integer;
begin
  perform pg_temp.act_as_anon();

  -- CASO 24 — anon no lee NADA salvo el menú público.
  foreach t in array array[
    'branches','users_profile','tables','waiter_tables','table_sessions',
    'orders','order_items','payments','push_subscriptions','events_log'
  ] loop
    execute format('select count(*) from public.%I', t) into n;
    if n <> 0 then
      raise exception 'FALLO CASO 24 — anon ve % fila(s) en % (esperado 0)', n, t;
    end if;
  end loop;

  -- restaurants ni siquiera es alcanzable a nivel de privilegios para anon.
  perform pg_temp.assert_privilege_error(
    $q$ select count(*) from public.restaurants $q$,
    'CASO 24 [grant] (anon toca la tabla restaurants)');

  -- CASO 26 — menú público: solo categorías activas de tenants activos...
  -- (acotado a los tenants del fixture: la policy del menú es cross-tenant a
  -- propósito, así que sin el filtro esto contaría también el seed de dev.)
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_categories
        where restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                                'cccccccc-cccc-cccc-cccc-cccccccccccc') $q$,
    2, 'CASO 26 (categorías visibles para anon: solo activas de A y B)');
  -- ...y solo ítems cuya categoría esté activa. El ítem "Oculto A" cuelga de una
  -- categoría apagada: si aparece, apagar una categoría dejó de ocultar su
  -- contenido en el menú público. Los agotados SÍ se ven (se muestran como
  -- "agotado", F2).
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                                'cccccccc-cccc-cccc-cccc-cccccccccccc') $q$,
    4, 'CASO 26 (ítems visibles para anon: 2 de A activos + 2 de B)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where id = 'a5555555-0000-0000-0000-000000000003' $q$,
    0, 'CASO 26 (ítem de una categoría apagada visible para anon)');
  -- Archivado = "ya no lo vendemos": no existe para el comensal. Distinto de
  -- agotado (is_available = false), que sí aparece marcado como tal.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where id = 'a5555555-0000-0000-0000-000000000004' $q$,
    0, 'CASO 26 (ítem archivado visible para anon)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where id = 'a5555555-0000-0000-0000-000000000002' $q$,
    1, 'CASO 26 (ítem agotado: tiene que seguir visible para anon, F2)');
  -- Tenant suspendido: no hay menú público.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where restaurant_id = 'cccccccc-cccc-cccc-cccc-cccccccccccc' $q$,
    0, 'CASO 26 (menú de un tenant suspendido)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_categories
        where restaurant_id = 'cccccccc-cccc-cccc-cccc-cccccccccccc' $q$,
    0, 'CASO 26 (categorías de un tenant suspendido)');
  -- El branding sí se resuelve por slug (es la razón de existir de la función),
  -- de a un restaurante por vez: no hay forma de listarlos todos.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.get_restaurant_by_slug('rest-a-test') $q$,
    1, 'CASO 26 (branding público por slug)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.get_restaurant_by_slug('no-existe-test') $q$,
    0, 'CASO 26 (slug inexistente devuelve filas)');

  -- CASO 25 — anon no escribe nada.
  perform pg_temp.assert_denied(
    $q$ insert into public.table_sessions (restaurant_id, table_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a1111111-0000-0000-0000-000000000002') $q$,
    'CASO 25 [policy] (anon abre una sesión de mesa)');
  perform pg_temp.assert_denied(
    $q$ insert into public.orders (restaurant_id, table_session_id)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'a2222222-0000-0000-0000-000000000001') $q$,
    'CASO 25 [policy] (anon crea un pedido)');
  perform pg_temp.assert_denied(
    $q$ insert into public.order_items (order_id, menu_item_id, qty, unit_price)
        values ('a6666666-0000-0000-0000-000000000001',
                'a5555555-0000-0000-0000-000000000001', 1, 1) $q$,
    'CASO 25 [policy] (anon agrega ítems a un pedido)');
  perform pg_temp.assert_denied(
    $q$ insert into public.payments (restaurant_id, table_session_id, amount, method, status)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a2222222-0000-0000-0000-000000000001', 1, 'cash', 'approved') $q$,
    'CASO 25 [policy] (anon registra un pago aprobado)');
  perform pg_temp.assert_denied(
    $q$ insert into public.push_subscriptions (restaurant_id, user_id, endpoint, keys_p256dh, keys_auth)
        values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                'a3333333-0000-0000-0000-000000000002', 'https://push.test/anon', 'k', 'k') $q$,
    'CASO 25 [policy] (anon inserta una suscripción push)');
  perform pg_temp.assert_denied(
    $q$ update public.menu_items set price = 1
        where id = 'a5555555-0000-0000-0000-000000000001' $q$,
    'CASO 25 [policy] (anon cambia un precio del menú público)');
  perform pg_temp.assert_denied(
    $q$ update public.table_sessions set status = 'closed'
        where id = 'a2222222-0000-0000-0000-000000000001' $q$,
    'CASO 25 [policy] (anon cierra una sesión)');
  -- La RPC de pago manual es SECURITY DEFINER: el grant es lo único que la
  -- protege, y anon no lo tiene (las default privileges del proyecto se lo daban).
  perform pg_temp.assert_privilege_error(
    $q$ select public.register_manual_payment(
          'a2222222-0000-0000-0000-000000000002', 'cash') $q$,
    'CASO 25 [grant] (anon ejecuta la RPC de pago manual)');

  raise notice 'OK — bloque 3 (anon).';
end;
$$;

reset role;

-- ══════════════════════════════════════════════════════════════════════════════
-- BLOQUE 4 — Re-lectura con privilegios de owner (≈ service_role).
-- docs/06: "cada test negativo de escritura relee con service_role y confirma
-- que el dato no cambió". Acá se verifica que nada de lo denegado arriba haya
-- dejado rastro, y que lo permitido sí lo haya dejado.
-- ══════════════════════════════════════════════════════════════════════════════
do $$
declare
  v_text text;
  v_num  numeric;
begin
  -- Todo este bloque corre sin RLS (el owner la bypassa), así que cada conteo va
  -- acotado a los tenants del fixture: si contáramos global, el seed de dev
  -- —que el README manda correr antes— haría fallar el test avisando de una fuga
  -- inexistente.

  -- Caso 4 — sanidad del fixture: el owner sí ve los dos tenants.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions
        where restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') $q$,
    3, 'CASO 4 (owner/service_role ve las 3 sesiones del fixture)');

  -- Nada se movió de tenant ni se creó de más.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.tables
        where restaurant_id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb' $q$,
    1, 'CASO 32 (mesas de B tras los intentos cross-tenant)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.waiter_tables
        where restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') $q$,
    2, 'CASO 10 (asignaciones del fixture tras los intentos cross-tenant)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions
        where table_id = 'b1111111-0000-0000-0000-000000000001' $q$,
    1, 'CASO 11 (sesiones sobre la mesa de B: no quedó ninguna colada de A)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments
        where table_session_id = 'b2222222-0000-0000-0000-000000000001' $q$,
    1, 'CASO 16 (pagos contra la sesión de B)');
  -- El único payment nuevo es el que registró la RPC.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments
        where restaurant_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    2, 'CASO 16 (payments de A: el del fixture + el de la RPC)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments where status = 'approved'
        and restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                              'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') $q$,
    1, 'CASO 16 (payments aprobados: solo el de la RPC)');
  -- El monto lo calculó la función, no el cliente: 2×500 + 1×600 = 1600.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.payments
        where status = 'approved' and method = 'cash' and amount = 1600
          and table_session_id = 'a2222222-0000-0000-0000-000000000001' $q$,
    1, 'CASO 16 (el pago de la RPC quedó con el monto sumado de los order_items)');
  -- Y dejó la traza de auditoría completa: payment_approved + session_closed.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.events_log
        where table_session_id = 'a2222222-0000-0000-0000-000000000001'
          and type in ('payment_approved', 'session_closed') $q$,
    2, 'CASO 16 (eventos que dejó la RPC)');
  -- 4 y no 3: el ABM archiva, no borra. Ningún plato desapareció de la tabla.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where restaurant_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' $q$,
    4, 'CASO 13 (ítems de A: no se coló ninguno en categoría ajena ni se borró)');
  perform pg_temp.assert_count(
    $q$ select count(*) from public.menu_items
        where id = 'a5555555-0000-0000-0000-000000000003' and archived_at is not null $q$,
    1, 'CASO 13 (el plato que archivó adminA quedó archivado)');
  -- 2 del fixture + los 2 que agregó la RPC. Ninguno vino de un rol cliente.
  perform pg_temp.assert_count(
    $q$ select count(*) from public.events_log
        where restaurant_id in ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
                                'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') $q$,
    4, 'CASO 18 (auditoría: solo lo del fixture y lo de la RPC)');

  -- Valores puntuales que debían quedar como estaban.
  select status into v_text from public.table_sessions
   where id = 'b2222222-0000-0000-0000-000000000001';
  if v_text <> 'open' then
    raise exception 'FALLO CASO 11 — la sesión de B quedó en %, esperado open', v_text;
  end if;

  -- La sesión cobrada quedó cerrada y con fecha: la mesa se liberó.
  select ts.status into v_text from public.table_sessions ts
   where ts.id = 'a2222222-0000-0000-0000-000000000001';
  if v_text <> 'closed' then
    raise exception 'FALLO CASO 16 — sA1 quedó en %, esperado closed tras el pago manual', v_text;
  end if;
  perform pg_temp.assert_count(
    $q$ select count(*) from public.table_sessions
        where id = 'a2222222-0000-0000-0000-000000000001' and closed_at is not null $q$,
    1, 'CASO 16 (sA1 quedó cerrada sin closed_at)');

  select status into v_text from public.orders
   where id = 'b6666666-0000-0000-0000-000000000001';
  if v_text <> 'sent' then
    raise exception 'FALLO CASO 14 — la order de B quedó en %, esperado sent', v_text;
  end if;

  select price into v_num from public.menu_items
   where id = 'b5555555-0000-0000-0000-000000000001';
  if v_num <> 500 then
    raise exception 'FALLO CASO 13 — el precio del ítem de B quedó en %, esperado 500', v_num;
  end if;

  select up.role into v_text from public.users_profile up
   where up.id = 'a3333333-0000-0000-0000-000000000002';
  if v_text <> 'waiter' then
    raise exception 'FALLO CASO 30 — waiterA1 quedó con role %, esperado waiter', v_text;
  end if;

  select restaurant_id::text into v_text from public.users_profile
   where id = 'a3333333-0000-0000-0000-000000000001';
  if v_text <> 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa' then
    raise exception 'FALLO CASO 30 — adminA quedó en el tenant %', v_text;
  end if;

  select endpoint into v_text from public.push_subscriptions
   where id = 'a9999999-0000-0000-0000-000000000002';
  if v_text <> 'https://push.test/a2' then
    raise exception 'FALLO CASO 17 — la suscripción de waiterA2 quedó en %', v_text;
  end if;

  -- Lo permitido sí dejó rastro (si esto falla, los "denegados" de arriba podrían
  -- estar pasando porque nada funciona, no porque RLS haga su trabajo).
  select logo_url into v_text from public.restaurants
   where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  if v_text is distinct from 'https://cdn.test/logo-a.png' then
    -- Si esto falla, falta una de las dos capas sobre restaurants: el grant
    -- select de columnas (sin él, 42501 al filtrar por id) o la policy de SELECT
    -- (sin ella, el WHERE del UPDATE no ve la fila y afecta 0 filas en silencio).
    raise exception 'FALLO CASO 5 — el branding de A no se actualizó (logo_url = %)', coalesce(v_text, 'null');
  end if;

  select logo_url into v_text from public.restaurants
   where id = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  if v_text is not null then
    raise exception 'FALLO CASO 5 — el branding de B fue modificado desde A (logo_url = %)', v_text;
  end if;

  select status into v_text from public.orders
   where id = 'a6666666-0000-0000-0000-000000000001';
  if v_text <> 'delivered' then
    -- waiterA1 tiene que poder avanzar el estado de su propia mesa.
    raise exception 'FALLO CASO 20 — la order de A quedó en %, esperado delivered', v_text;
  end if;

  raise notice 'OK — bloque 4 (re-lectura con service_role).';
  raise notice 'OK — todos los casos de aislamiento multi-tenant pasaron.';
end;
$$;

-- No persistir nada: es un test.
rollback;
