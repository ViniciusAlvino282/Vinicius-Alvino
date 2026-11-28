begin;

alter table integracao_privada.observacoes_simuladas
  add column identificador_observado text check (
    identificador_observado is null or identificador_observado ~ '(^[1-9][0-9]{7,14}@s[.]whatsapp[.]net$|^[0-9]+@lid$)'
  );

create or replace function integracao_privada.observar_mudanca_simulada(p_execucao_id uuid,p_operacao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  efeito integracao_privada.efeitos_mudanca_simulada%rowtype;
  identificador text;
  resultado text;
  observacao uuid;
begin
  select * into efeito from integracao_privada.efeitos_mudanca_simulada
    where operacao_id=p_operacao_id and execucao_id=p_execucao_id;
  if not found then return jsonb_build_object('presenca','inconclusivo'); end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.grupo_evento_id for update;
  select coalesce(p.lid,p.pn) into identificador from integracao_privada.participantes_simulados p
    where p.evento_id=efeito.grupo_evento_id and p.pn=efeito.pn;
  resultado := case when found then 'presente' else 'ausente' end;
  insert into integracao_privada.observacoes_simuladas(efeito_id,presenca,identificador_observado)
    values (efeito.id,resultado,identificador) returning id into observacao;
  return jsonb_build_object('observacaoId',observacao,'eventoId',efeito.id,'presenca',resultado);
end;
$$;

create or replace function public.reconciliar_inclusao_integracao(p_execucao_id uuid,p_operacao_id uuid,p_observacao_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  op public.operacoes_grupo_whatsapp%rowtype;
  efeito integracao_privada.efeitos_mudanca_simulada%rowtype;
  observacao integracao_privada.observacoes_simuladas%rowtype;
  jid text;
begin
  perform 1 from integracao_privada.execucoes where id=p_execucao_id
    and criada_por=ator and status in ('ativa','encerrando') for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='adicionar';
  if not found then return 'prova_indisponivel'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='adicionar' for update;
  if not found then return 'prova_indisponivel'; end if;
  if op.mutacao_reconciliada_em is not null then
    return case when op.resultado->'reconciliacao_mutacao'->>'observacao_id'=p_observacao_id::text
      then op.status else 'prova_indisponivel' end;
  end if;
  if op.status<>'indeterminada' or op.mutacao_inicio_em is null then return 'operacao_nao_reconciliavel'; end if;

  select e.* into efeito from integracao_privada.efeitos_mudanca_simulada e
    join integracao_privada.efeitos_criacao_simulada c on c.id=e.grupo_evento_id and c.execucao_id=e.execucao_id
    join public.grupos_whatsapp g on g.id=op.grupo_id and g.execucao_integracao_id=e.execucao_id and g.whatsapp_group_id=c.jid
    where e.operacao_id=op.id and e.execucao_id=p_execucao_id and e.acao=op.acao
      and e.aluno_id=op.aluno_id and e.pn=op.mutacao_pn and e.marcador_em=op.mutacao_inicio_em
      and e.executor_id=op.executor_integracao_lease_id;
  if not found then return 'indeterminada'; end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.grupo_evento_id for update;
  if not found then return 'indeterminada'; end if;
  select * into observacao from integracao_privada.observacoes_simuladas where id=p_observacao_id
    and efeito_id=efeito.id and observado_em>=greatest(efeito.efetuado_em,op.mutacao_retorno_em);
  if not found or observacao.presenca<>'presente'
    or exists(select 1 from integracao_privada.observacoes_simuladas o
      where o.efeito_id=efeito.id and o.observado_em>observacao.observado_em)
    or exists(select 1 from integracao_privada.efeitos_mudanca_simulada e
      where e.grupo_evento_id=efeito.grupo_evento_id and e.pn=efeito.pn and e.id<>efeito.id
        and e.efetuado_em>=efeito.efetuado_em)
    or not exists(select 1 from integracao_privada.participantes_simulados p
      join integracao_privada.efeitos_criacao_simulada c on c.id=p.evento_id
      where p.evento_id=efeito.grupo_evento_id and p.pn=efeito.pn and not p.administrador
        and integracao_privada.verificar_identidade_simulada(p_execucao_id,c.jid,
          observacao.identificador_observado,efeito.pn)='verificado')
    or not coalesce(public.inclusao_elegivel_para_mutacao(op),false) then return 'indeterminada'; end if;

  update public.operacoes_grupo_whatsapp set mutacao_reconciliada_em=clock_timestamp(),
    resultado=resultado || jsonb_build_object('reconciliacao_mutacao',jsonb_build_object(
      'administrador_id',ator,'executor_original_id',efeito.executor_id,'evento_id',efeito.id,
      'observacao_id',observacao.id,'observado_em',observacao.observado_em,'presenca',observacao.presenca,
      'identificador_observado',observacao.identificador_observado))
    where id=op.id and execucao_integracao_id=p_execucao_id;
  select c.jid into strict jid from integracao_privada.efeitos_criacao_simulada c where c.id=efeito.grupo_evento_id;
  perform integracao_privada.confirmar_inclusao_grupo_whatsapp(op.id,null,null,null,
    jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',op.id,'grupo_jid',jid,
      'participante_jid',efeito.pn,'consulta_whatsapp_confirmada',true,'membro_encontrado',true,
      'consulta_posterior_confirmada',true,'observacao_id',observacao.id),
    p_execucao_id,efeito.executor_id,false,ator);
  return 'concluida';
end;
$$;

create or replace function public.reconciliar_criacao_integracao(p_execucao_id uuid,p_operacao_id uuid,p_observacao_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  op public.operacoes_criacao_grupo_whatsapp%rowtype;
  prova integracao_privada.observacoes_criacao_simulada%rowtype;
  efeito integracao_privada.efeitos_criacao_simulada%rowtype;
  participantes jsonb;
  evidencia jsonb;
  retorno text;
begin
  perform 1 from integracao_privada.execucoes where id=p_execucao_id
    and criada_por=ator and status in ('ativa','encerrando') for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  select e.* into efeito from integracao_privada.efeitos_criacao_simulada e
    join integracao_privada.observacoes_criacao_simulada o on o.grupo_evento_id=e.id
    where e.execucao_id=p_execucao_id and e.operacao_id=p_operacao_id and o.id=p_observacao_id;
  if not found then return 'indeterminada'; end if;
  retorno := integracao_privada.recuperar_jid_criacao_integracao(
    p_execucao_id,p_operacao_id,efeito.namespace_id,efeito.id,true);
  if retorno not in ('jid_recuperado','jid_ja_persistido') then return 'indeterminada'; end if;
  select * into strict op from public.operacoes_criacao_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id for update;
  if op.status='concluida' and op.resultado->'reconciliacao_administrativa'->>'observacao_id'=p_observacao_id::text then
    return 'confirmado';
  end if;
  if op.status<>'indeterminada' then return 'operacao_nao_reconciliavel'; end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.id for update;
  if not found then return 'indeterminada'; end if;
  select * into strict prova from integracao_privada.observacoes_criacao_simulada where id=p_observacao_id;
  if prova.observado_em<efeito.retornado_em
    or prova.metadados is distinct from integracao_privada.consultar_grupo_simulado(p_execucao_id,efeito.jid)
    or exists(select 1 from integracao_privada.efeitos_mudanca_simulada e
      where e.grupo_evento_id=efeito.id and e.efetuado_em>=prova.observado_em)
    or exists(select 1 from integracao_privada.observacoes_criacao_simulada o
      where o.grupo_evento_id=efeito.id and o.observado_em>prova.observado_em)
    or exists(select 1 from jsonb_array_elements(prova.metadados->'participants') p
      where integracao_privada.verificar_identidade_simulada(p_execucao_id,efeito.jid,
        coalesce(p->>'lid',p->>'id'),p->>'phoneNumber') is distinct from 'verificado')
    or not exists(select 1 from integracao_privada.participantes_simulados p
      where p.evento_id=efeito.id and p.pn=op.conta_criacao and p.administrador) then
    return 'indeterminada';
  end if;
  evidencia := jsonb_build_object('execucao_id',p_execucao_id,'operacao_id',op.id,
    'referencia',op.referencia_criacao,'grupo_jid',efeito.jid,'addressing_mode','pn',
    'bot',jsonb_build_object('jid',op.conta_criacao,'papel','admin'),'observacao_id',prova.id,
    'reconciliacao_administrativa',jsonb_build_object('administrador_id',ator,'executor_original_id',efeito.origem_id,
      'observacao_id',prova.id,'evento_id',efeito.id,'namespace_id',efeito.namespace_id));
  select jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'identificador',p.jid_planejado,
    'status',case when s.pn is not null then 'presente' else 'ausente' end,'lista_comparavel',true) order by p.ordem)
    into participantes from public.participantes_criacao_grupo_whatsapp p
    left join integracao_privada.participantes_simulados s
      on s.evento_id=efeito.id and s.pn=p.jid_planejado and not s.administrador
    where p.operacao_criacao_id=op.id and p.execucao_integracao_id=p_execucao_id;
  if participantes is not null then
    retorno := integracao_privada.confirmar_criacao_grupo_whatsapp_multipla(
      op.id,null,null,evidencia || jsonb_build_object('participantes',participantes),
      p_execucao_id,efeito.origem_id,ator);
    if retorno<>'confirmado' then return retorno; end if;
  else
    if not exists(select 1 from integracao_privada.participantes_simulados s
        where s.evento_id=efeito.id and s.pn=op.primeiro_jid_planejado and not s.administrador)
      or not exists(select 1 from integracao_privada.elegiveis_criacao_grupo_multipla(op.turma_id,p_execucao_id) e
        where (e.aluno_id,e.matricula_id,e.pagamento_id,e.jid)=
          (op.primeiro_aluno_id,op.primeira_matricula_id,op.primeiro_pagamento_id,op.primeiro_jid_planejado)) then
      return 'indeterminada';
    end if;
    perform integracao_privada.confirmar_criacao_grupo_whatsapp(op.id,null,null,evidencia || jsonb_build_object(
      'consulta_conclusiva',true,'participante_inicial_confirmado',true,
      'aluno_id',op.primeiro_aluno_id,'participante_jid_planejado',op.primeiro_jid_planejado),
      p_execucao_id,efeito.origem_id,ator);
  end if;
  return 'confirmado';
end;
$$;

commit;
