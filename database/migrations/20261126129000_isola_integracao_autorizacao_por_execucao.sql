
begin;

-- Sem login direto e sem heranca dos papeis genericos da Data API.
do $$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='magika_integracao') then
    create role magika_integracao nologin noinherit nosuperuser nobypassrls nocreaterole nocreatedb;
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname='magika_integracao'
      and (rolcanlogin or rolinherit or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication))
    or exists (select 1 from pg_catalog.pg_auth_members m
      join pg_catalog.pg_roles r on r.oid=m.member where r.rolname='magika_integracao') then
    raise exception 'Papel magika_integracao existente possui privilegios incompativeis.';
  end if;

  if not exists (select 1 from pg_catalog.pg_roles where rolname='magika_integracao_api') then
    create role magika_integracao_api nologin noinherit nosuperuser nobypassrls nocreaterole nocreatedb;
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname='magika_integracao_api'
      and (rolcanlogin or rolinherit or rolsuper or rolbypassrls or rolcreaterole or rolcreatedb or rolreplication))
    or exists (select 1 from pg_catalog.pg_auth_members m
      join pg_catalog.pg_roles r on r.oid=m.member where r.rolname='magika_integracao_api') then
    raise exception 'Proprietario da API de integracao possui privilegios incompativeis.';
  end if;
  if exists (select 1 from pg_catalog.pg_roles where rolname='authenticator') then
    grant magika_integracao to authenticator with admin false, inherit false, set true;
  end if;
end $$;

create schema integracao_privada;
revoke all on schema integracao_privada from public, anon, authenticated, service_role, magika_integracao;
grant usage on schema public to magika_integracao;
grant usage on schema integracao_privada, auth to magika_integracao_api;
grant execute on function auth.uid() to magika_integracao_api;
revoke execute on function public.proteger_correlacao_criacao_whatsapp() from public;

-- O cadastro e exclusivamente um bootstrap privilegiado. Identidades
-- desabilitadas continuam cadastradas para que o hook nunca as devolva ao CRM.
create table integracao_privada.identidades (
  usuario_id uuid primary key references auth.users(id) on delete restrict,
  papel text not null check (papel in ('administrador','executor')),
  habilitada boolean not null default true
);
create table integracao_privada.execucoes (
  id uuid primary key,
  nome text not null check (char_length(btrim(nome)) between 1 and 120),
  status text not null default 'preparando' check (status in ('preparando','ativa','encerrando','encerrada','falha')),
  criada_em timestamptz not null default clock_timestamp(),
  criada_por uuid not null references integracao_privada.identidades(usuario_id),
  encerramento_solicitado_em timestamptz,
  encerramento_solicitado_por uuid references integracao_privada.identidades(usuario_id)
);
create table integracao_privada.autorizacoes (
  id uuid primary key default gen_random_uuid(),
  execucao_id uuid not null references integracao_privada.execucoes(id),
  usuario_id uuid not null references integracao_privada.identidades(usuario_id),
  autorizada_em timestamptz not null default clock_timestamp(),
  autorizada_por uuid not null references integracao_privada.identidades(usuario_id),
  valida_ate timestamptz not null,
  revogada_em timestamptz,
  revogada_por uuid references integracao_privada.identidades(usuario_id),
  motivo_revogacao text,
  check (valida_ate > autorizada_em)
);
create unique index integracao_autorizacao_aberta on integracao_privada.autorizacoes(execucao_id,usuario_id)
  where revogada_em is null;

alter table integracao_privada.identidades enable row level security;
alter table integracao_privada.execucoes enable row level security;
alter table integracao_privada.autorizacoes enable row level security;
revoke all on all tables in schema integracao_privada from public, anon, authenticated, service_role, magika_integracao;

-- GoTrue entrega user_id do evento autenticado. O hook modifica apenas o papel
-- para identidades cadastradas. A autorizacao da execucao permanece no banco.
create function integracao_privada.custom_access_token_hook(evento jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from integracao_privada.identidades i where i.usuario_id=(evento->>'user_id')::uuid) then
    return pg_catalog.jsonb_set(evento,'{claims,role}','"magika_integracao"');
  end if;
  return evento;
end $$;
revoke all on function integracao_privada.custom_access_token_hook(jsonb) from public, anon, authenticated, service_role, magika_integracao;
do $$
begin
  if exists (select 1 from pg_catalog.pg_roles where rolname='supabase_auth_admin') then
    grant usage on schema integracao_privada to supabase_auth_admin;
    grant execute on function integracao_privada.custom_access_token_hook(jsonb) to supabase_auth_admin;
  end if;
end $$;

create function integracao_privada.identidade(p_papel text)
returns uuid language plpgsql set search_path = '' as $$
declare u uuid := auth.uid();
begin
  perform 1 from integracao_privada.identidades i
    where i.usuario_id=u and i.papel=p_papel and i.habilitada for share;
  if not found or current_setting('role',true) is distinct from 'magika_integracao' then
    raise exception using errcode='42501',message='Identidade de integracao nao autorizada.';
  end if;
  return u;
end $$;
revoke all on function integracao_privada.identidade(text) from public, anon, authenticated, service_role, magika_integracao;

-- Ordem dos locks: identidade, execucao, autorizacao. Operacoes de negocio
-- futuras devem adquirir seus locks somente depois dessa verificacao.
create function integracao_privada.verificar_executor(p_execucao_id uuid)
returns void language plpgsql set search_path = '' as $$
declare u uuid := integracao_privada.identidade('executor');
begin
  perform 1 from integracao_privada.execucoes e where e.id=p_execucao_id and e.status='ativa' for share;
  if not found then raise exception using errcode='42501',message='Execucao de integracao indisponivel.'; end if;
  perform 1 from integracao_privada.autorizacoes a where a.execucao_id=p_execucao_id and a.usuario_id=u
    and a.revogada_em is null and a.valida_ate>clock_timestamp() for share;
  if not found then raise exception using errcode='42501',message='Execucao de integracao indisponivel.'; end if;
end $$;
revoke all on function integracao_privada.verificar_executor(uuid) from public, anon, authenticated, service_role, magika_integracao;

create function public.verificar_execucao_integracao(p_execucao_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  return true;
end $$;

create function public.criar_execucao_integracao(p_execucao_id uuid,p_nome text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := integracao_privada.identidade('administrador');
begin
  insert into integracao_privada.execucoes(id,nome,criada_por)
    values(p_execucao_id,btrim(p_nome),u) on conflict(id) do nothing;
  if not exists(select 1 from integracao_privada.execucoes e
    where e.id=p_execucao_id and e.criada_por=u and e.nome=btrim(p_nome)) then
    raise exception using errcode='42501',message='Execucao de integracao indisponivel.';
  end if;
  return p_execucao_id;
end $$;

create function public.autorizar_executor_integracao(p_execucao_id uuid,p_usuario_id uuid,p_valida_ate timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare u uuid := integracao_privada.identidade('administrador'); autorizacao uuid;
begin
  if p_valida_ate is null or not isfinite(p_valida_ate) or p_valida_ate<=clock_timestamp()
    or not exists(select 1 from integracao_privada.identidades i
      where i.usuario_id=p_usuario_id and i.papel='executor' and i.habilitada) then
    raise exception using errcode='42501',message='Executor ou validade incompativel.';
  end if;
  perform 1 from integracao_privada.execucoes e where e.id=p_execucao_id and e.criada_por=u
    and e.status in ('preparando','ativa') for update;
  if not found then raise exception using errcode='42501',message='Execucao de integracao indisponivel.'; end if;
  select a.id into autorizacao from integracao_privada.autorizacoes a where a.execucao_id=p_execucao_id
    and a.usuario_id=p_usuario_id and a.revogada_em is null and a.valida_ate=p_valida_ate;
  if found then return autorizacao; end if;
  update integracao_privada.autorizacoes set revogada_em=clock_timestamp(),revogada_por=u,motivo_revogacao='substituida'
    where execucao_id=p_execucao_id and usuario_id=p_usuario_id and revogada_em is null;
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values(p_execucao_id,p_usuario_id,u,p_valida_ate) returning id into autorizacao;
  return autorizacao;
end $$;

create function public.revogar_executor_integracao(p_execucao_id uuid,p_usuario_id uuid,p_motivo text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare u uuid := integracao_privada.identidade('administrador');
begin
  perform 1 from integracao_privada.execucoes e where e.id=p_execucao_id and e.criada_por=u for update;
  if not found then raise exception using errcode='42501',message='Execucao de integracao indisponivel.'; end if;
  update integracao_privada.autorizacoes set revogada_em=clock_timestamp(),revogada_por=u,
    motivo_revogacao=left(nullif(btrim(p_motivo),''),500)
    where execucao_id=p_execucao_id and usuario_id=p_usuario_id and revogada_em is null;
  return found;
end $$;

-- A transicao final depende do inventario de leases e de mutacoes, que
-- pertence a integracao dos objetos operacionais. Esta RPC so fecha a entrada.
create function public.solicitar_encerramento_integracao(p_execucao_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare u uuid := integracao_privada.identidade('administrador');
begin
  update integracao_privada.execucoes
    set status='encerrando',encerramento_solicitado_em=clock_timestamp(),encerramento_solicitado_por=u
    where id=p_execucao_id and criada_por=u and status in ('preparando','ativa');
  return found;
end $$;

revoke all on function public.verificar_execucao_integracao(uuid),public.criar_execucao_integracao(uuid,text),
  public.autorizar_executor_integracao(uuid,uuid,timestamptz),public.revogar_executor_integracao(uuid,uuid,text),
  public.solicitar_encerramento_integracao(uuid) from public, anon, authenticated, service_role;
grant execute on function public.verificar_execucao_integracao(uuid),public.criar_execucao_integracao(uuid,text),
  public.autorizar_executor_integracao(uuid,uuid,timestamptz),public.revogar_executor_integracao(uuid,uuid,text),
  public.solicitar_encerramento_integracao(uuid) to magika_integracao;


-- Os definers necessitam acesso apenas ao cadastro privado, e nao ao CRM.
-- SELECT ... FOR SHARE exige UPDATE; as politicas isolam o papel NOLOGIN.
grant select,update(usuario_id) on integracao_privada.identidades to magika_integracao_api;
grant select,insert,update on integracao_privada.execucoes,integracao_privada.autorizacoes to magika_integracao_api;
create policy api_identidades on integracao_privada.identidades for select to magika_integracao_api using (true);
create policy api_lock_identidades on integracao_privada.identidades for update to magika_integracao_api
  using (true) with check (false);
create policy api_execucoes on integracao_privada.execucoes for all to magika_integracao_api using (true) with check (true);
create policy api_autorizacoes on integracao_privada.autorizacoes for all to magika_integracao_api using (true) with check (true);
grant execute on function integracao_privada.identidade(text), integracao_privada.verificar_executor(uuid)
  to magika_integracao_api;

alter function integracao_privada.custom_access_token_hook(jsonb) owner to magika_integracao_api;
alter function public.verificar_execucao_integracao(uuid) owner to magika_integracao_api;
alter function public.criar_execucao_integracao(uuid,text) owner to magika_integracao_api;
alter function public.autorizar_executor_integracao(uuid,uuid,timestamptz) owner to magika_integracao_api;
alter function public.revogar_executor_integracao(uuid,uuid,text) owner to magika_integracao_api;
alter function public.solicitar_encerramento_integracao(uuid) owner to magika_integracao_api;

-- Um JWT emitido antes do cadastro ou da ativacao do hook ainda pode trazer
-- authenticated. A politica restritiva se soma as permissoes do CRM.
create function integracao_privada.identidade_crm()
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (
    select 1 from integracao_privada.identidades i where i.usuario_id = auth.uid()
  )
$$;
revoke all on function integracao_privada.identidade_crm() from public, anon, authenticated, service_role;
grant execute on function integracao_privada.identidade_crm() to authenticated;
alter function integracao_privada.identidade_crm() owner to magika_integracao_api;

do $$
declare
  objeto record;
begin
  for objeto in
    select c.relname, c.relrowsecurity
    from pg_catalog.pg_class c
    join pg_catalog.pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
      and (has_table_privilege('authenticated', c.oid, 'SELECT,INSERT,UPDATE,DELETE')
        or has_any_column_privilege('authenticated', c.oid, 'SELECT,INSERT,UPDATE'))
  loop
    if not objeto.relrowsecurity then
      raise exception 'Tabela acessivel a authenticated sem RLS: %', objeto.relname;
    end if;
    execute format(
      'create policy excluir_identidade_tecnica on public.%I as restrictive for all to authenticated using ((select integracao_privada.identidade_crm())) with check ((select integracao_privada.identidade_crm()))',
      objeto.relname
    );
  end loop;
end $$;

commit;
