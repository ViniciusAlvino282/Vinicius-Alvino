-- Aplicar após a trilha congelada. A confirmação existente enfileira os demais elegíveis.
begin;

alter table public.participantes_criacao_grupo_whatsapp
  drop constraint participantes_criacao_grupo_whatsapp_ordem_check,
  add constraint participantes_criacao_grupo_whatsapp_ordem_check check (ordem between 1 and 20);

CREATE OR REPLACE FUNCTION integracao_privada.reservar_criacao_grupo_whatsapp_multipla(p_turma_id uuid, p_worker_id uuid, p_lease_segundos integer, p_max_participantes integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  lista jsonb;
  primeiro record;
begin
  if p_max_participantes is null or p_max_participantes not between 2 and 20 then
    raise exception 'O limite da reserva multipla deve estar entre 2 e 20.';
  end if;

  -- O núcleo da reserva mantém o advisory lock da turma até o fim da transação.
  select * into strict r from integracao_privada.reservar_criacao_grupo_whatsapp(p_turma_id, p_worker_id, p_lease_segundos,p_execucao_id,p_identidade);
  if r.status is distinct from 'reserva_adquirida' then
    return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object('lease_token', null);
  end if;

  with elegiveis as materialized (
    select * from integracao_privada.elegiveis_criacao_grupo_multipla(p_turma_id,p_execucao_id)
  ), por_aluno as (
    select distinct on (e.aluno_id) e.*
    from elegiveis e
    where e.jid is not null and not exists (
      select 1 from elegiveis conflito
      where conflito.jid = e.jid and conflito.aluno_id <> e.aluno_id
    )
    order by e.aluno_id, e.pago_em, e.matricula_id, e.pagamento_id
  ), por_jid as (
    select distinct on (e.jid) e.* from por_aluno e
    order by e.jid, e.pago_em, e.aluno_id, e.pagamento_id
  ), selecionados as (
    select e.* from por_jid e
    order by e.pago_em, e.aluno_id, e.pagamento_id
    limit p_max_participantes
  )
  insert into public.participantes_criacao_grupo_whatsapp (
    operacao_criacao_id, aluno_id, matricula_id, pagamento_id, ordem, jid_planejado, execucao_integracao_id
  )
  select r.operacao_id, e.aluno_id, e.matricula_id, e.pagamento_id,
    pg_catalog.row_number() over (order by e.pago_em, e.aluno_id, e.pagamento_id), e.jid, p_execucao_id
  from selecionados e;

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('aluno_id', p.aluno_id, 'jid', p.jid_planejado) order by p.ordem)
  into lista from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = r.operacao_id and p.execucao_integracao_id is not distinct from p_execucao_id;

  if lista is null then
    perform integracao_privada.marcar_falha_criacao_grupo_whatsapp(r.operacao_id, p_worker_id, r.lease_token, 'Nenhum telefone em formato internacional elegivel.',p_execucao_id,p_identidade);
    return pg_catalog.jsonb_build_object('status', 'aguardando_aluno');
  end if;
  select p.aluno_id, p.matricula_id, p.pagamento_id, a.telefone into strict primeiro
  from public.participantes_criacao_grupo_whatsapp p join public.alunos a on a.id = p.aluno_id
  where p.operacao_criacao_id = r.operacao_id and p.execucao_integracao_id is not distinct from p_execucao_id and p.ordem = 1;
  update public.operacoes_criacao_grupo_whatsapp
  set primeiro_aluno_id = primeiro.aluno_id, primeira_matricula_id = primeiro.matricula_id,
      primeiro_pagamento_id = primeiro.pagamento_id
  where id = r.operacao_id and execucao_integracao_id is not distinct from p_execucao_id;
  return pg_catalog.to_jsonb(r) || pg_catalog.jsonb_build_object(
    'participantes', lista, 'primeiro_aluno_id', primeiro.aluno_id, 'telefone', primeiro.telefone
  );
end $function$;

-- As RPCs de reserva já mantêm o lock da turma durante este INSERT.
create function integracao_privada.impedir_segunda_criacao_grupo_whatsapp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if exists (
    select 1 from public.turmas_grupos_whatsapp tg
    where tg.turma_id = new.turma_id
      and tg.execucao_integracao_id is not distinct from new.execucao_integracao_id
  ) or exists (
    select 1 from public.operacoes_criacao_grupo_whatsapp op
    where op.turma_id = new.turma_id
      and op.execucao_integracao_id is not distinct from new.execucao_integracao_id
      and op.status = 'concluida'
  ) then
    raise exception 'Turma já possui histórico de grupo WhatsApp.' using errcode = '23514';
  end if;
  return new;
end $$;

create trigger impedir_segunda_criacao_grupo_whatsapp
before insert on public.operacoes_criacao_grupo_whatsapp
for each row when (new.status = 'processando')
execute function integracao_privada.impedir_segunda_criacao_grupo_whatsapp();

revoke all on function integracao_privada.impedir_segunda_criacao_grupo_whatsapp()
  from public, anon, authenticated, service_role;

create function magika_private.crm_listar_impedimentos_capacidade_whatsapp(p_limite integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  ocorrencias jsonb;
begin
  if auth.uid() is null or coalesce(magika_private.perfil(), '') <> 'administrador' then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  if p_limite is null or p_limite not between 1 and 100 then
    raise exception 'Limite de consulta invalido' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(to_jsonb(o) order by o.updated_at desc, o.operacao_id), '[]'::jsonb)
    into ocorrencias
  from (
    select op.id as operacao_id, op.grupo_id, op.aluno_id, op.status, op.updated_at, op.agendada_para
    from public.operacoes_grupo_whatsapp op
    where op.execucao_integracao_id is null and op.acao = 'adicionar'
      and op.status in ('falha', 'indeterminada')
      and op.resultado #>> '{diagnostico_erro,categoria}' = 'capacidade_grupo_whatsapp'
    order by op.updated_at desc, op.id
    limit p_limite
  ) o;
  return ocorrencias;
end $$;

create function public.crm_listar_impedimentos_capacidade_whatsapp(p_limite integer default 100)
returns jsonb language sql stable set search_path = '' as $$
  select magika_private.crm_listar_impedimentos_capacidade_whatsapp(p_limite)
$$;

revoke all on function magika_private.crm_listar_impedimentos_capacidade_whatsapp(integer)
  from public, anon, authenticated, service_role;
revoke all on function public.crm_listar_impedimentos_capacidade_whatsapp(integer)
  from public, anon, authenticated, service_role;
grant execute on function magika_private.crm_listar_impedimentos_capacidade_whatsapp(integer) to authenticated;
grant execute on function public.crm_listar_impedimentos_capacidade_whatsapp(integer) to authenticated;

commit;
