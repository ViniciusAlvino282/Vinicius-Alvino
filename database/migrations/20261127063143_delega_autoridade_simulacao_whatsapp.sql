begin;

do $$
begin
  if not exists (select 1 from pg_roles where rolname='magika_simulador') then
    create role magika_simulador nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
  end if;
  if exists (select 1 from pg_roles where rolname='magika_simulador' and
    (rolcanlogin or rolinherit or rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls))
    or exists (select 1 from pg_auth_members where member='magika_simulador'::regrole)
    or exists (select 1 from pg_roles r
      where r.rolname in ('anon','authenticated','authenticator','service_role','magika_integracao','magika_integracao_api')
        and pg_has_role(r.oid,'magika_simulador','MEMBER')) then
    raise exception 'Papel do simulador incompatível com a delegação.';
  end if;
end;
$$;
grant usage on schema integracao_privada to magika_simulador;

create table integracao_privada.grupos_simulados (
  evento_id uuid primary key references integracao_privada.efeitos_criacao_simulada(id)
);
create table integracao_privada.participantes_simulados (
  evento_id uuid not null references integracao_privada.grupos_simulados(evento_id),
  pn text not null check (pn ~ '^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$'),
  lid text check (lid ~ '^[0-9]+@lid$'),
  administrador boolean not null default false,
  primary key (evento_id,pn),
  unique (evento_id,lid)
);
alter table integracao_privada.grupos_simulados enable row level security;
alter table integracao_privada.participantes_simulados enable row level security;
revoke all on integracao_privada.grupos_simulados,integracao_privada.participantes_simulados
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador;

create function integracao_privada.executar_criacao_simulada(p_execucao_id uuid,p_operacao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  efeito record;
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
begin
  select * into strict efeito from integracao_privada.criar_grupo_simulado(p_execucao_id,p_operacao_id);
  insert into integracao_privada.grupos_simulados(evento_id) values (efeito.evento_id)
    on conflict do nothing;
  if found then
    select * into strict op from public.operacoes_criacao_grupo_whatsapp
      where id=p_operacao_id and execucao_integracao_id=p_execucao_id;
    insert into integracao_privada.participantes_simulados(evento_id,pn)
    select efeito.evento_id,p.jid_planejado from public.participantes_criacao_grupo_whatsapp p
      where p.operacao_criacao_id=op.id and p.execucao_integracao_id=p_execucao_id;
    if not found then
      insert into integracao_privada.participantes_simulados(evento_id,pn)
        values (efeito.evento_id,op.primeiro_jid_planejado);
    end if;
    insert into integracao_privada.participantes_simulados(evento_id,pn,administrador)
      values (efeito.evento_id,op.conta_criacao,true);
  end if;
  return jsonb_build_object('eventoId',efeito.evento_id,'namespaceId',efeito.namespace_id,'jid',efeito.jid);
end;
$$;

create function integracao_privada.consultar_grupo_simulado(p_execucao_id uuid,p_jid text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id',e.jid,'subject',e.nome_enviado,'addressingMode','pn',
    'participants',coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id',p.pn,'phoneNumber',p.pn,'lid',p.lid,
        'admin',case when p.administrador then 'admin' end)) order by p.pn)
      from integracao_privada.participantes_simulados p where p.evento_id=e.id
    ),'[]'::jsonb))
  from integracao_privada.efeitos_criacao_simulada e
  join integracao_privada.grupos_simulados g on g.evento_id=e.id
  where e.execucao_id=p_execucao_id and e.jid=p_jid;
$$;

revoke all on function integracao_privada.executar_criacao_simulada(uuid,uuid),
  integracao_privada.consultar_grupo_simulado(uuid,text)
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador;
grant execute on function integracao_privada.executar_criacao_simulada(uuid,uuid),
  integracao_privada.consultar_grupo_simulado(uuid,text) to magika_simulador;

-- Descoberta de resposta perdida sem chamar novamente a ação criadora.
create function public.localizar_efeito_criacao_integracao(p_execucao_id uuid,p_operacao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare efeito jsonb;
begin
  perform integracao_privada.verificar_executor(p_execucao_id);
  select jsonb_build_object('eventoId',e.id,'namespaceId',e.namespace_id,'jid',e.jid,
    'operacaoId',e.operacao_id,'execucaoId',e.execucao_id,'turmaId',e.turma_id,
    'referencia',e.referencia,'conta',e.conta,'nome',e.nome_enviado,'recebidoEm',e.retornado_em)
  into efeito from integracao_privada.efeitos_criacao_simulada e
  join integracao_privada.grupos_simulados g on g.evento_id=e.id
  where e.execucao_id=p_execucao_id and e.operacao_id=p_operacao_id and e.origem_id=auth.uid();
  return efeito;
end;
$$;
revoke all on function public.localizar_efeito_criacao_integracao(uuid,uuid)
  from public, anon, authenticated, service_role, magika_simulador;
grant execute on function public.localizar_efeito_criacao_integracao(uuid,uuid) to magika_integracao;

create table integracao_privada.efeitos_mudanca_simulada (
  id uuid primary key default gen_random_uuid(),
  operacao_id uuid not null unique,
  execucao_id uuid not null,
  grupo_evento_id uuid not null references integracao_privada.grupos_simulados(evento_id),
  executor_id uuid not null references integracao_privada.identidades(usuario_id),
  aluno_id uuid not null,
  pn text not null,
  acao text not null check (acao in ('adicionar','remover')),
  marcador_em timestamptz not null,
  efetuado_em timestamptz not null default clock_timestamp(),
  versao integer not null default 1 check (versao=1),
  check (efetuado_em>=marcador_em),
  foreign key (operacao_id,execucao_id) references public.operacoes_grupo_whatsapp(id,chave_escopo_integracao),
  foreign key (aluno_id,execucao_id) references public.alunos(id,chave_escopo_integracao)
);
create table integracao_privada.observacoes_simuladas (
  id uuid primary key default gen_random_uuid(),
  efeito_id uuid not null references integracao_privada.efeitos_mudanca_simulada(id),
  presenca text not null check (presenca in ('presente','ausente')),
  observado_em timestamptz not null default clock_timestamp()
);
alter table integracao_privada.efeitos_mudanca_simulada enable row level security;
alter table integracao_privada.observacoes_simuladas enable row level security;
revoke all on integracao_privada.efeitos_mudanca_simulada,integracao_privada.observacoes_simuladas
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador;

create function integracao_privada.executar_mudanca_simulada(p_execucao_id uuid,p_operacao_id uuid,p_acao text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  op public.operacoes_grupo_whatsapp%rowtype;
  evento uuid;
  grupo_evento uuid;
  titular uuid;
begin
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao=p_acao;
  if not found then raise exception using errcode='42501',message='Mutação simulada indisponível.'; end if;
  titular := op.executor_integracao_lease_id;
  perform 1 from integracao_privada.identidades
    where usuario_id=titular and papel='executor' and habilitada for share;
  if not found then raise exception using errcode='42501',message='Mutação simulada indisponível.'; end if;
  perform 1 from integracao_privada.execucoes where id=p_execucao_id and status='ativa' for share;
  if not found then raise exception using errcode='42501',message='Mutação simulada indisponível.'; end if;
  perform 1 from integracao_privada.autorizacoes
    where execucao_id=p_execucao_id and usuario_id=titular and revogada_em is null
      and valida_ate>clock_timestamp() for share;
  if not found then raise exception using errcode='42501',message='Mutação simulada indisponível.'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao=p_acao
      and executor_integracao_lease_id=titular for update;
  if not found or op.mutacao_inicio_em is null then
    raise exception using errcode='42501',message='Mutação simulada indisponível.';
  end if;
  select e.id into evento from integracao_privada.efeitos_mudanca_simulada e
    where e.operacao_id=op.id and e.execucao_id=p_execucao_id and e.marcador_em=op.mutacao_inicio_em;
  if found then return jsonb_build_object('eventoId',evento); end if;
  if op.status <> 'processando' or op.lease_expires_at is null or op.lease_expires_at<=clock_timestamp()
    or op.mutacao_pn is null or not exists (
      select 1 from integracao_privada.autorizacoes
      where execucao_id=p_execucao_id and usuario_id=titular and revogada_em is null
        and valida_ate>clock_timestamp()
    ) then
    raise exception using errcode='42501',message='Mutação simulada indisponível.';
  end if;

  select s.evento_id into grupo_evento from public.grupos_whatsapp g
    join integracao_privada.efeitos_criacao_simulada e on e.jid=g.whatsapp_group_id and e.execucao_id=p_execucao_id
    join integracao_privada.grupos_simulados s on s.evento_id=e.id
    where g.id=op.grupo_id and g.execucao_integracao_id=p_execucao_id for update of s;
  if not found or exists (select 1 from integracao_privada.participantes_simulados
    where evento_id=grupo_evento and pn=op.mutacao_pn and administrador) then
    raise exception using errcode='42501',message='Participante ou grupo indisponível.';
  end if;
  if op.acao='adicionar' then
    insert into integracao_privada.participantes_simulados(evento_id,pn)
    values (grupo_evento,op.mutacao_pn) on conflict do nothing;
  else
    delete from integracao_privada.participantes_simulados where evento_id=grupo_evento and pn=op.mutacao_pn;
  end if;
  insert into integracao_privada.efeitos_mudanca_simulada
    (operacao_id,execucao_id,grupo_evento_id,executor_id,aluno_id,pn,acao,marcador_em)
  values (op.id,p_execucao_id,grupo_evento,titular,op.aluno_id,op.mutacao_pn,op.acao,op.mutacao_inicio_em)
  returning id into evento;
  return jsonb_build_object('eventoId',evento);
end;
$$;

create function integracao_privada.observar_mudanca_simulada(p_execucao_id uuid,p_operacao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  efeito integracao_privada.efeitos_mudanca_simulada%rowtype;
  resultado text;
  observacao uuid;
begin
  select * into efeito from integracao_privada.efeitos_mudanca_simulada
    where operacao_id=p_operacao_id and execucao_id=p_execucao_id;
  if not found then return jsonb_build_object('presenca','inconclusivo'); end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.grupo_evento_id for update;
  resultado := case when exists (select 1 from integracao_privada.participantes_simulados
    where evento_id=efeito.grupo_evento_id and pn=efeito.pn)
    then 'presente' else 'ausente' end;
  insert into integracao_privada.observacoes_simuladas(efeito_id,presenca)
  values (efeito.id,resultado) returning id into observacao;
  return jsonb_build_object('observacaoId',observacao,'eventoId',efeito.id,'presenca',resultado);
end;
$$;

revoke all on function integracao_privada.executar_mudanca_simulada(uuid,uuid,text),
  integracao_privada.observar_mudanca_simulada(uuid,uuid)
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador;
grant execute on function integracao_privada.executar_mudanca_simulada(uuid,uuid,text),
  integracao_privada.observar_mudanca_simulada(uuid,uuid) to magika_simulador;

commit;
