-- ╔══════════════════════════════════════════════════════════════════════════╗
-- ║ RESET TOTAL — borra todo el schema de la app y lo deja en cero             ║
-- ║                                                                            ║
-- ║  ⚠️  DESTRUCTIVO E IRREVERSIBLE. Borra TODAS las tablas, datos, funciones  ║
-- ║      y políticas de la app, más los usuarios de prueba de auth.            ║
-- ║                                                                            ║
-- ║  ⚠️  SOLO PARA ENTORNOS DE DESARROLLO. Nunca contra un proyecto con datos  ║
-- ║      de restaurantes reales.                                               ║
-- ║                                                                            ║
-- ║ Si acabás de crear un proyecto Supabase nuevo y vacío, NO hace falta       ║
-- ║ correr esto: andá directo al paso 2 del README.                           ║
-- ╚══════════════════════════════════════════════════════════════════════════╝

-- ─── 1. Schemas de la app ────────────────────────────────────────────────────
-- `drop schema public` exige ser DUEÑO del schema, y en proyectos Supabase
-- recientes `public` pertenece a supabase_admin mientras el SQL Editor corre como
-- postgres. Por eso se intenta el camino rápido y, si rebota por permisos, se cae
-- a borrar objeto por objeto (que solo necesita ser dueño de cada objeto, y los
-- creó postgres al aplicar las migraciones). El resultado es el mismo y el
-- usuario no tiene que diagnosticar nada.
do $$
declare
  r record;
begin
  begin
    execute 'drop schema public cascade';
    execute 'create schema public';
    execute 'alter schema public owner to postgres';
    raise notice 'Reset: schema public recreado.';
  exception when insufficient_privilege or wrong_object_type then
    raise notice 'Reset: sin permiso para dropear el schema public; borro objeto por objeto.';
    -- Vistas primero (dependen de tablas), después tablas, después funciones.
    -- Se saltean los objetos que pertenecen a una extensión (deptype 'e'): esos
    -- los maneja la extensión y dropearlos aborta todo el bloque.
    for r in
      select c.oid::regclass::text as obj,
             case c.relkind when 'v' then 'view'
                            when 'm' then 'materialized view'
                            else 'table' end as kind,
             case c.relkind when 'v' then 0 when 'm' then 1 else 2 end as orden
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public'
        and c.relkind in ('r', 'p', 'v', 'm', 'f')
        and not exists (
          select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e'
        )
      order by 3
    loop
      execute format('drop %s if exists %s cascade', r.kind, r.obj);
    end loop;

    for r in
      select p.oid::regprocedure::text as sig,
             case p.prokind when 'p' then 'procedure' else 'function' end as kind
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public'
        and p.prokind in ('f', 'p')   -- agregados y ventana quedan afuera: no usamos
        and not exists (
          select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e'
        )
    loop
      execute format('drop %s if exists %s cascade', r.kind, r.sig);
    end loop;
  end;
end;
$$;

drop schema if exists app cascade;

-- ─── 2. Restaurar `public` como lo espera Supabase ───────────────────────────
-- Sin estos grants, PostgREST no ve el schema y toda la API devuelve 404.
-- Idempotente: si el bloque de arriba fue por el camino "objeto por objeto", el
-- schema nunca se borró y estos grants simplemente se reafirman.
grant usage  on schema public to anon, authenticated, service_role;
grant create on schema public to postgres, service_role;
grant all    on schema public to postgres;

alter default privileges in schema public
  grant all on tables    to postgres, anon, authenticated, service_role;
alter default privileges in schema public
  grant all on functions to postgres, anon, authenticated, service_role;
alter default privileges in schema public
  grant all on sequences to postgres, anon, authenticated, service_role;

-- ─── 3. Usuarios de prueba ───────────────────────────────────────────────────
-- Los usuarios viven en auth.users, que NO se borra con el schema public.
-- Si quedan, el seed falla por email duplicado.
--
-- Acotado al TLD .test (admin@demo.test, mozo1@demo.test, los del test de
-- aislamiento). Si usás otros dominios para dev, agregalos acá.
-- auth.identities y auth.sessions caen por FK cascade.
delete from auth.users where email like '%.test';

-- ─── 4. Verificación ─────────────────────────────────────────────────────────
-- Las tres tienen que dar 0. Si alguna no da 0, algo quedó vivo.
select
  (select count(*) from pg_tables    where schemaname = 'public')     as tablas_public,
  (select count(*) from pg_namespace where nspname    = 'app')        as schema_app,
  (select count(*) from auth.users   where email like '%.test')       as usuarios_test;
