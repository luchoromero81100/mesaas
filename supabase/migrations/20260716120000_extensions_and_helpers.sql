-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ Extensiones y helpers de tenant                                            ║
-- ║ Aplicar en orden en el SQL Editor de Supabase. Ver supabase/README.md.     ║
-- ╚══════════════════════════════════════════════════════════════════════════╝

-- gen_random_uuid(), funciones de cifrado
create extension if not exists pgcrypto;

-- Schema propio para helpers de la app (no tocar public más de lo necesario).
create schema if not exists app;

-- ─── Helpers que leen los claims del JWT ─────────────────────────────────────
-- El JWT del staff lleva restaurant_id y role en app_metadata (ver 02-arquitectura.md).
-- Se leen desde request.jwt.claims para que las políticas RLS puedan filtrar por
-- tenant. Los tests de aislamiento setean este mismo claim con set_config().

create or replace function app.current_restaurant_id()
returns uuid
language sql
stable
as $$
  select nullif(
    coalesce(
      nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'app_metadata' ->> 'restaurant_id',
      nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'restaurant_id'
    ),
    ''
  )::uuid
$$;

create or replace function app.current_user_role()
returns text
language sql
stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claims', true), '')::jsonb -> 'app_metadata' ->> 'role',
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'
  )
$$;

create or replace function app.is_admin()
returns boolean
language sql
stable
as $$
  select app.current_user_role() = 'admin'
$$;

-- Nota: los helpers que consultan tablas (waiter_owns_table, waiter_owns_session,
-- restaurant_is_active) se definen en la migración de RLS, ya que las tablas que
-- referencian todavía no existen en este punto (las funciones SQL se validan al
-- crearse).

-- ─── Permisos sobre el schema de helpers ─────────────────────────────────────
-- Las políticas RLS invocan estas funciones como el rol que consulta.
grant usage on schema app to anon, authenticated, service_role;
grant execute on all functions in schema app to anon, authenticated, service_role;
alter default privileges in schema app
  grant execute on functions to anon, authenticated, service_role;
