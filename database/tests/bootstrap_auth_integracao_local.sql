
-- Apenas para o PostgreSQL isolado usado pelo runner, sem GoTrue/PostgREST.
create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable set search_path='' as $$
  select (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid
$$;
