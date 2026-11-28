begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  admin uuid := (contexto->>'administrador')::uuid;
  worker uuid := (contexto->>'worker')::uuid;
  item jsonb;
  op uuid;
  prova uuid;
  antiga uuid;
  compensacao uuid;
  grupo_jid text;
  lista jsonb := '[]';
  qtd integer;
  primeira uuid := (contexto->>'inclusao')::uuid;
  efeito_primeira integracao_privada.efeitos_mudanca_simulada%rowtype;
  prova_controlada uuid;
  grupo_primeira uuid;
begin
  select o.id into strict prova from integracao_privada.observacoes_simuladas o
    join integracao_privada.efeitos_mudanca_simulada e on e.id=o.efeito_id where e.operacao_id=primeira;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  if not public.finalizar_inclusao_integracao(escopo,primeira,worker,(contexto->>'inclusaoLease')::uuid,
       'indeterminada','Resposta perdida') then raise exception 'Inclusão não preservada como indeterminada.'; end if;
  reset role;
  select * into strict efeito_primeira from integracao_privada.efeitos_mudanca_simulada where operacao_id=primeira;
  select grupo_id into strict grupo_primeira from public.operacoes_grupo_whatsapp where id=primeira;
  for cenario in 1..6 loop
    begin
      prova_controlada := prova;
      if cenario=1 then
        delete from integracao_privada.participantes_simulados
          where evento_id=efeito_primeira.grupo_evento_id and pn=efeito_primeira.pn;
        execute 'set local role magika_simulador';
        prova_controlada := (integracao_privada.observar_mudanca_simulada(escopo,primeira)->>'observacaoId')::uuid;
      elsif cenario=2 then
        update public.grupos_whatsapp set whatsapp_group_id='mg-int-'||gen_random_uuid()||'@g.us' where id=grupo_primeira;
      elsif cenario=3 then
        update integracao_privada.participantes_simulados set lid=null
          where evento_id=efeito_primeira.grupo_evento_id and pn=efeito_primeira.pn;
      elsif cenario=4 then
        update integracao_privada.efeitos_mudanca_simulada set pn=efeito_primeira.pn,
          grupo_evento_id=efeito_primeira.grupo_evento_id,efetuado_em=clock_timestamp()
          where operacao_id=(contexto->'remocoes'->0->>'operacao')::uuid;
      elsif cenario=5 then
        update integracao_privada.participantes_simulados set lid='990200001@lid'
          where evento_id<>efeito_primeira.grupo_evento_id and administrador;
      else
        update integracao_privada.participantes_simulados set lid=null
          where evento_id=efeito_primeira.grupo_evento_id and pn=efeito_primeira.pn;
        update integracao_privada.participantes_simulados set lid='990200001@lid'
          where evento_id=efeito_primeira.grupo_evento_id and administrador;
      end if;
      execute 'set local role magika_integracao';
      perform set_config('request.jwt.claims',jsonb_build_object('sub',admin,'role','magika_integracao')::text,true);
      if public.reconciliar_inclusao_integracao(escopo,primeira,prova_controlada) is distinct from 'indeterminada' then
        raise exception 'Aceitou prova incompatível no caso de inclusão controlada %.',cenario;
      end if;
      reset role;
      if exists(select 1 from public.periodos_acesso where grupo_id=grupo_primeira and aluno_id=efeito_primeira.aluno_id)
        or not exists(select 1 from public.operacoes_grupo_whatsapp where id=primeira and status='indeterminada') then
        raise exception 'Prova insuficiente alterou o acesso ou o bloqueio.';
      end if;
      raise sqlstate 'P7141';
    exception when sqlstate 'P7141' then null;
    end;
  end loop;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin,'role','magika_integracao')::text,true);
  if public.reconciliar_inclusao_integracao(escopo,primeira,gen_random_uuid()) is distinct from 'indeterminada'
    or public.reconciliar_inclusao_integracao((contexto->>'outroEscopo')::uuid,primeira,prova) is distinct from 'prova_indisponivel'
    or public.reconciliar_inclusao_integracao(escopo,primeira,prova) is distinct from 'concluida'
    or public.reconciliar_inclusao_integracao(escopo,primeira,prova) is distinct from 'concluida' then
    raise exception 'Reconciliação da primeira concessão ou replay recusados.';
  end if;
  reset role;
  if not exists(select 1 from public.operacoes_grupo_whatsapp
      where id=primeira and resultado->'reconciliacao_mutacao'->>'identificador_observado'='990200001@lid') then
    raise exception 'Reconciliação da inclusão não preservou o LID observado.';
  end if;
  for item in select value from jsonb_array_elements(contexto->'remocoes') loop
    op := (item->>'operacao')::uuid;
    select o.id into strict prova from integracao_privada.observacoes_simuladas o
      join integracao_privada.efeitos_mudanca_simulada e on e.id=o.efeito_id
      where e.operacao_id=op order by o.observado_em desc limit 1;
    select o.id into strict antiga from integracao_privada.observacoes_simuladas o
      join integracao_privada.efeitos_mudanca_simulada e on e.id=o.efeito_id
      where e.operacao_id=op order by o.observado_em asc limit 1;
    if antiga=prova then raise exception 'Fixture de observação antiga inválida.'; end if;
    select count(*) into qtd from public.periodos_acesso p
      join public.operacoes_grupo_whatsapp o on o.aluno_id=p.aluno_id and o.grupo_id=p.grupo_id
      where o.id=op;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if not public.finalizar_remocao_integracao(escopo,op,worker,(item->>'lease')::uuid,'indeterminada','Resposta perdida','{}') then
      raise exception 'Falha ao preservar remoção indeterminada.';
    end if;
    begin
      perform public.reconciliar_remocao_integracao(escopo,op,prova);
      raise exception 'Executor reconciliou sua própria operação.';
    exception when insufficient_privilege then null;
    end;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',admin,'role','magika_integracao')::text,true);
    if public.reconciliar_remocao_integracao(escopo,op,antiga) is distinct from 'indeterminada'
      or public.reconciliar_remocao_integracao(escopo,op,gen_random_uuid()) is distinct from 'indeterminada'
      or public.reconciliar_remocao_integracao((contexto->>'outroEscopo')::uuid,op,prova) is distinct from 'prova_indisponivel'
      or public.reconciliar_remocao_integracao(escopo,op,prova) is distinct from 'concluida'
      or public.reconciliar_remocao_integracao(escopo,op,prova) is distinct from 'concluida' then
      raise exception 'Reconciliação não aplicou prova, atualidade e replay.';
    end if;
    reset role;
    select o.compensacao_operacao_id,g.whatsapp_group_id into strict compensacao,grupo_jid
      from public.operacoes_grupo_whatsapp o join public.grupos_whatsapp g on g.id=o.grupo_id
      where o.id=op and o.executor_integracao_lease_id=titular
        and o.resultado->'reconciliacao_mutacao'->>'administrador_id'=admin::text;
    if compensacao is null then raise exception 'Compensação não vinculada.'; end if;
    lista := lista || jsonb_build_array(item || jsonb_build_object('compensacao',compensacao,'grupo',grupo_jid,'contagem',qtd));
  end loop;
  update auditoria_transporte.contexto set dados=dados || jsonb_build_object('compensacoes',lista);
end
$$;
commit;

begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  worker uuid := (contexto->>'worker')::uuid;
  item jsonb;
  compensacao uuid;
  lease uuid;
  lista jsonb := '[]';
begin
  for item in select value from jsonb_array_elements(contexto->'compensacoes') loop
    compensacao := (item->>'compensacao')::uuid;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if public.proxima_compensacao_integracao(escopo) is null then
      raise exception 'Compensação não disponível no escopo.';
    end if;
    if public.proxima_compensacao_integracao((contexto->>'outroEscopo')::uuid) is not null then
      raise exception 'Compensação atravessou a fronteira para B.';
    end if;
    select lease_token into strict lease from public.reivindicar_inclusao_integracao(escopo,worker,compensacao);
    if not public.transicionar_inclusao_integracao(escopo,compensacao,worker,lease,'autorizar',item->>'pn')
      or not public.transicionar_inclusao_integracao(escopo,compensacao,worker,lease,'iniciar',item->>'pn') then
      raise exception 'Compensação sem marcador de inclusão.';
    end if;
    reset role;
    execute 'set local role service_role';
    if public.proxima_compensacao_whatsapp() is not distinct from compensacao then
      raise exception 'Compensação de integração apareceu na fila operacional.';
    end if;
    reset role;
    lista := lista || jsonb_build_array(item || jsonb_build_object('lease',lease));
  end loop;
  update auditoria_transporte.contexto set dados=dados || jsonb_build_object('compensacoes',lista);
end
$$;
commit;
