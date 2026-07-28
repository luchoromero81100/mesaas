-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ Seed de desarrollo                                                         ║
-- ║ 1 restaurante demo · 6 mesas · menú de parrillada · 1 admin · 2 waiters    ║
-- ║                                                                            ║
-- ║ Idempotente: usa IDs fijos + ON CONFLICT. Correr DESPUÉS de las 3          ║
-- ║ migraciones. NO usar en producción (crea usuarios con password conocido).  ║
-- ║                                                                            ║
-- ║ Logins de prueba (password: demo1234):                                     ║
-- ║   admin@demo.test   → rol admin                                            ║
-- ║   mozo1@demo.test   → rol waiter (mesas 1,2,3)                             ║
-- ║   mozo2@demo.test   → rol waiter (mesas 4,5,6)                             ║
-- ╚══════════════════════════════════════════════════════════════════════════╝

begin;

-- ─── Restaurante (tenant) ─────────────────────────────────────────────────────
insert into public.restaurants (id, name, slug, subscription_status, primary_color)
values (
  '11111111-1111-1111-1111-111111111111',
  'Parrilla Demo',
  'parrilla-demo',
  'active',
  '#B23A1E'
)
on conflict (id) do nothing;

insert into public.branches (id, restaurant_id, name, address)
values (
  '22222222-2222-2222-2222-222222222222',
  '11111111-1111-1111-1111-111111111111',
  'Sucursal Centro',
  'Av. 18 de Julio 1234'
)
on conflict (id) do nothing;

-- ─── Mesas (6) ────────────────────────────────────────────────────────────────
insert into public.tables (id, restaurant_id, branch_id, number, qr_token)
values
  ('a0000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 1, 'c0000000-0000-0000-0000-000000000001'),
  ('a0000000-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 2, 'c0000000-0000-0000-0000-000000000002'),
  ('a0000000-0000-0000-0000-000000000003', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 3, 'c0000000-0000-0000-0000-000000000003'),
  ('a0000000-0000-0000-0000-000000000004', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 4, 'c0000000-0000-0000-0000-000000000004'),
  ('a0000000-0000-0000-0000-000000000005', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 5, 'c0000000-0000-0000-0000-000000000005'),
  ('a0000000-0000-0000-0000-000000000006', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 6, 'c0000000-0000-0000-0000-000000000006')
on conflict (id) do nothing;

-- ─── Menú de parrillada ───────────────────────────────────────────────────────
insert into public.menu_categories (id, restaurant_id, name, sort_order)
values
  ('d0000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 'Entradas', 1),
  ('d0000000-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111', 'Parrilla', 2),
  ('d0000000-0000-0000-0000-000000000003', '11111111-1111-1111-1111-111111111111', 'Guarniciones', 3),
  ('d0000000-0000-0000-0000-000000000004', '11111111-1111-1111-1111-111111111111', 'Bebidas', 4),
  ('d0000000-0000-0000-0000-000000000005', '11111111-1111-1111-1111-111111111111', 'Postres', 5)
on conflict (id) do nothing;

-- IDs fijos: sin ellos el `on conflict` no tiene contra qué chocar (el id se
-- generaría distinto en cada corrida) y correr el seed dos veces dejaba 32 platos.
insert into public.menu_items (id, restaurant_id, category_id, name, description, price, is_available)
values
  -- Entradas
  ('f0000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000001', 'Provoleta', 'Provolone a la parrilla con orégano y aceite de oliva', 320, true),
  ('f0000000-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000001', 'Chorizo criollo', 'Con pan y chimichurri', 180, true),
  ('f0000000-0000-0000-0000-000000000003', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000001', 'Empanada de carne', 'Unidad, al horno de barro', 90, true),
  -- Parrilla
  ('f0000000-0000-0000-0000-000000000004', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000002', 'Asado de tira', 'Corte de tira, 400g aprox.', 680, true),
  ('f0000000-0000-0000-0000-000000000005', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000002', 'Entraña', 'Jugosa, a punto', 780, true),
  ('f0000000-0000-0000-0000-000000000006', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000002', 'Bife de chorizo', '350g', 720, true),
  ('f0000000-0000-0000-0000-000000000007', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000002', 'Pollo a la parrilla', 'Con hierbas', 520, true),
  ('f0000000-0000-0000-0000-000000000008', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000002', 'Mollejas', 'Crocantes, con limón', 640, false),
  -- Guarniciones
  ('f0000000-0000-0000-0000-000000000009', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000003', 'Papas fritas', 'Porción', 240, true),
  ('f0000000-0000-0000-0000-00000000000a', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000003', 'Ensalada mixta', 'Lechuga, tomate y cebolla', 220, true),
  ('f0000000-0000-0000-0000-00000000000b', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000003', 'Puré de papa', 'Casero', 200, true),
  -- Bebidas
  ('f0000000-0000-0000-0000-00000000000c', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000004', 'Agua sin gas 500ml', '', 90, true),
  ('f0000000-0000-0000-0000-00000000000d', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000004', 'Refresco lata', 'Varios sabores', 130, true),
  ('f0000000-0000-0000-0000-00000000000e', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000004', 'Copa de vino tinto', 'Tannat de la casa', 260, true),
  -- Postres
  ('f0000000-0000-0000-0000-00000000000f', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000005', 'Flan casero', 'Con dulce de leche', 210, true),
  ('f0000000-0000-0000-0000-000000000010', '11111111-1111-1111-1111-111111111111', 'd0000000-0000-0000-0000-000000000005', 'Helado 2 bochas', 'Consultar sabores', 190, true)
on conflict (id) do nothing;

-- ─── Usuarios staff (auth.users) ──────────────────────────────────────────────
-- Insertamos directo en auth.users para dev. raw_app_meta_data lleva restaurant_id
-- y role → el JWT los expone en app_metadata y RLS filtra por ellos.
--
-- Los cuatro campos de token van en '' y no en null a propósito: en varias
-- versiones de GoTrue son NOT NULL sin default, y con null el login devuelve un
-- 500 bastante opaco. Es lo que hace el snippet oficial de Supabase.
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
  confirmation_token, recovery_token, email_change, email_change_token_new,
  created_at, updated_at
)
values
  (
    '00000000-0000-0000-0000-000000000000',
    'e0000000-0000-0000-0000-000000000001',
    'authenticated', 'authenticated', 'admin@demo.test',
    crypt('demo1234', gen_salt('bf')),
    now(),
    '{"provider":"email","providers":["email"],"restaurant_id":"11111111-1111-1111-1111-111111111111","role":"admin"}'::jsonb,
    '{"display_name":"Admin Demo"}'::jsonb,
    '', '', '', '',
    now(), now()
  ),
  (
    '00000000-0000-0000-0000-000000000000',
    'e0000000-0000-0000-0000-000000000002',
    'authenticated', 'authenticated', 'mozo1@demo.test',
    crypt('demo1234', gen_salt('bf')),
    now(),
    '{"provider":"email","providers":["email"],"restaurant_id":"11111111-1111-1111-1111-111111111111","role":"waiter"}'::jsonb,
    '{"display_name":"Mozo Uno"}'::jsonb,
    '', '', '', '',
    now(), now()
  ),
  (
    '00000000-0000-0000-0000-000000000000',
    'e0000000-0000-0000-0000-000000000003',
    'authenticated', 'authenticated', 'mozo2@demo.test',
    crypt('demo1234', gen_salt('bf')),
    now(),
    '{"provider":"email","providers":["email"],"restaurant_id":"11111111-1111-1111-1111-111111111111","role":"waiter"}'::jsonb,
    '{"display_name":"Mozo Dos"}'::jsonb,
    '', '', '', '',
    now(), now()
  )
on conflict (id) do nothing;

-- Identidad email para GoTrue (necesaria para login por password).
insert into auth.identities (
  id, user_id, identity_data, provider, provider_id, created_at, updated_at
)
values
  (gen_random_uuid(), 'e0000000-0000-0000-0000-000000000001',
   '{"sub":"e0000000-0000-0000-0000-000000000001","email":"admin@demo.test"}'::jsonb,
   'email', 'admin@demo.test', now(), now()),
  (gen_random_uuid(), 'e0000000-0000-0000-0000-000000000002',
   '{"sub":"e0000000-0000-0000-0000-000000000002","email":"mozo1@demo.test"}'::jsonb,
   'email', 'mozo1@demo.test', now(), now()),
  (gen_random_uuid(), 'e0000000-0000-0000-0000-000000000003',
   '{"sub":"e0000000-0000-0000-0000-000000000003","email":"mozo2@demo.test"}'::jsonb,
   'email', 'mozo2@demo.test', now(), now())
on conflict do nothing;

-- ─── Perfiles ─────────────────────────────────────────────────────────────────
insert into public.users_profile (id, restaurant_id, role, display_name)
values
  ('e0000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 'admin',  'Admin Demo'),
  ('e0000000-0000-0000-0000-000000000002', '11111111-1111-1111-1111-111111111111', 'waiter', 'Mozo Uno'),
  ('e0000000-0000-0000-0000-000000000003', '11111111-1111-1111-1111-111111111111', 'waiter', 'Mozo Dos')
on conflict (id) do nothing;

-- ─── Asignaciones mesero ↔ mesa ──────────────────────────────────────────────
-- restaurant_id explícito: las dos patas (waiter_id y table_id) son FKs compuestas
-- contra users_profile y tables, así que tienen que ser del mismo tenant.
insert into public.waiter_tables (restaurant_id, waiter_id, table_id)
values
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000001'),
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000002'),
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000003'),
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000004'),
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000005'),
  ('11111111-1111-1111-1111-111111111111', 'e0000000-0000-0000-0000-000000000003', 'a0000000-0000-0000-0000-000000000006')
on conflict do nothing;

commit;
