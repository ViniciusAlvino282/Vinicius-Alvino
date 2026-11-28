begin;

create function public.reconciliar_remocao_integracao(
  p_execucao_id uuid, p_operacao_id uuid, p_observacao_id uuid
) returns text language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  op public.operacoes_grupo_whatsapp%rowtype;
  efeito integracao_privada.efeitos_mudanca_simulada%rowtype;
  prova integracao_privada.observacoes_simuladas%rowtype;
  presente boolean;
  compensacao uuid;
  origem public.periodos_acesso%rowtype;
  motivo text;
  instante timestamptz;
begin
  perform 1 from integracao_privada.execucoes e
    where e.id=p_execucao_id and e.criada_por=ator and e.status in ('ativa','encerrando') for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;

  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='remover';
  if not found then return 'prova_indisponivel'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(op.aluno_id::text||':'||op.grupo_id::text,0));
  select * into op from public.operacoes_grupo_whatsapp
    where id=p_operacao_id and execucao_integracao_id=p_execucao_id and acao='remover' for update;
  if not found then return 'prova_indisponivel'; end if;
  if op.mutacao_reconciliada_em is not null then
    if op.resultado->'reconciliacao_mutacao'->>'observacao_id'=p_observacao_id::text then return op.status; end if;
    return 'prova_indisponivel';
  end if;
  if op.status<>'indeterminada' or op.mutacao_inicio_em is null then return 'operacao_nao_reconciliavel'; end if;

  select e.* into efeito from integracao_privada.efeitos_mudanca_simulada e
    join integracao_privada.efeitos_criacao_simulada c on c.id=e.grupo_evento_id and c.execucao_id=e.execucao_id
    join public.grupos_whatsapp g on g.id=op.grupo_id and g.execucao_integracao_id=e.execucao_id
      and g.whatsapp_group_id=c.jid
    where e.operacao_id=op.id and e.execucao_id=p_execucao_id and e.acao=op.acao
      and e.aluno_id=op.aluno_id and e.pn=op.mutacao_pn and e.marcador_em=op.mutacao_inicio_em
      and e.executor_id=op.executor_integracao_lease_id;
  if not found then return 'indeterminada'; end if;
  perform 1 from integracao_privada.grupos_simulados where evento_id=efeito.grupo_evento_id for update;
  if not found then return 'indeterminada'; end if;
  select * into prova from integracao_privada.observacoes_simuladas
    where id=p_observacao_id and efeito_id=efeito.id
      and observado_em>=greatest(efeito.efetuado_em,op.mutacao_retorno_em);
  if not found or exists (
    select 1 from integracao_privada.efeitos_mudanca_simulada e
      where e.grupo_evento_id=efeito.grupo_evento_id and e.pn=efeito.pn and e.id<>efeito.id
        and e.efetuado_em>=efeito.efetuado_em
  ) or exists (
    select 1 from integracao_privada.observacoes_simuladas o
      where o.efeito_id=efeito.id and o.observado_em>prova.observado_em
  ) then return 'indeterminada'; end if;
  presente := exists(select 1 from integracao_privada.participantes_simulados p
    where p.evento_id=efeito.grupo_evento_id and p.pn=efeito.pn);
  if presente is distinct from (prova.presenca='presente') then return 'indeterminada'; end if;

  instante := clock_timestamp();
  update public.operacoes_grupo_whatsapp set
    status=case when presente then 'cancelada' else 'concluida' end,
    mutacao_reconciliada_em=instante, concluido_em=case when not presente then instante end,
    worker_id=null,lease_token=null,lease_expires_at=null,ultimo_erro=null,updated_at=instante,
    resultado=coalesce(resultado,'{}') || jsonb_build_object('reconciliacao_mutacao',jsonb_build_object(
      'administrador_id',ator,'executor_original_id',efeito.executor_id,'evento_id',efeito.id,
      'observacao_id',prova.id,'observado_em',prova.observado_em,'presenca',prova.presenca))
    where id=op.id and execucao_integracao_id=p_execucao_id;
  update public.participacoes_grupo set status=case when presente then 'membro' else 'removido' end,
    saiu_em=case when not presente then coalesce(saiu_em,instante) end
    where aluno_id=op.aluno_id and grupo_id=op.grupo_id and execucao_integracao_id=p_execucao_id;
  if presente then return 'cancelada'; end if;

  if not exists(select 1 from public.alunos a where a.id=op.aluno_id and a.execucao_integracao_id=p_execucao_id
      and public.pn_cadastrado_elegivel(a.telefone)=op.mutacao_pn) then
    motivo:='identidade_atual_divergente';
  elsif not exists(select 1 from public.grupos_whatsapp g where g.id=op.grupo_id and g.execucao_integracao_id=p_execucao_id
      and g.ativo and g.autorizado and g.disponivel_no_whatsapp and g.modo_operacao='operacao_controlada') then
    motivo:='grupo_indisponivel';
  elsif exists(select 1 from public.operacoes_grupo_whatsapp o where o.execucao_integracao_id=p_execucao_id
      and o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id and o.id<>op.id
      and o.status in ('processando','indeterminada')) then
    motivo:='operacao_incompativel';
  else
    select o.id into compensacao from public.operacoes_grupo_whatsapp o
      where o.execucao_integracao_id=p_execucao_id and o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id
        and o.acao='adicionar' and o.status in ('pendente','falha') and o.agendada_para<=instante
        and o.compensacao_remocao_id is null and public.inclusao_elegivel_para_mutacao(o)
      order by (o.pagamento_id is null),o.created_at,o.id limit 1 for update;
    if compensacao is null then
      select p.* into origem from public.periodos_acesso p where p.execucao_integracao_id=p_execucao_id
        and p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id
        and public.periodo_vigente_para_reinsercao(p,clock_timestamp())
        order by p.termina_em desc,p.id limit 1 for update;
      if found and exists(select 1 from public.participacoes_grupo p where p.execucao_integracao_id=p_execucao_id
          and p.aluno_id=op.aluno_id and p.grupo_id=op.grupo_id and p.status='removido')
        and not exists(select 1 from public.operacoes_grupo_whatsapp o where o.execucao_integracao_id=p_execucao_id
          and o.aluno_id=op.aluno_id and o.grupo_id=op.grupo_id and o.acao='adicionar'
          and o.tipo_concessao='reinsercao' and o.periodo_origem_id=origem.id
          and o.status in ('pendente','falha','processando','indeterminada')) then
        insert into public.operacoes_grupo_whatsapp
          (aluno_id,grupo_id,execucao_integracao_id,acao,status,tipo_concessao,periodo_origem_id,chave_idempotencia,agendada_para)
          values (op.aluno_id,op.grupo_id,p_execucao_id,'adicionar','pendente','reinsercao',origem.id,op.id,instante)
          returning id into compensacao;
      else
        motivo:='sem_acesso_ou_concessao_elegivel';
      end if;
    end if;
  end if;
  if compensacao is not null then
    update public.operacoes_grupo_whatsapp set compensacao_remocao_id=op.id
      where id=compensacao and execucao_integracao_id=p_execucao_id;
  end if;
  update public.operacoes_grupo_whatsapp set compensacao_operacao_id=compensacao,
    resultado=resultado || jsonb_build_object('compensacao',jsonb_build_object('operacao_id',compensacao,'motivo',motivo,'em',instante))
    where id=op.id and execucao_integracao_id=p_execucao_id;
  return 'concluida';
end;
$$;

revoke all on function public.reconciliar_remocao_integracao(uuid,uuid,uuid)
  from public, anon, authenticated, service_role, magika_simulador, magika_integracao_api;
grant execute on function public.reconciliar_remocao_integracao(uuid,uuid,uuid) to magika_integracao;

commit;
