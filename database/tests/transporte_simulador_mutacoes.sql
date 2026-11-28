begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  worker uuid := (contexto->>'worker')::uuid;
  administrador uuid := (contexto->>'administrador')::uuid;
  reserva jsonb := contexto->'criacao'->0;
  operacao uuid := (reserva->>'operacao_id')::uuid;
  credencial uuid := (reserva->>'lease_token')::uuid;
  turma record;
  grupo uuid;
  grupo_remocao uuid;
  aluno uuid;
  matricula uuid;
  inclusao uuid;
  remocao uuid;
  pn constant text := '558191000099@s.whatsapp.net';
  pn_remocao text;
  prova uuid;
  prova_controlada uuid;
  evento_criacao uuid;
  lid_observado text;
  esperado text;
  inclusao_lease uuid;
  remocoes jsonb := '[]';
  aluno_reservado jsonb;
  produto_renovacao uuid;
  pagamento_novo uuid;
  periodo_original uuid;
  vencimento_original timestamptz;
begin
  for reserva in select value from jsonb_array_elements(contexto->'criacao') loop
    select o.id into strict prova from integracao_privada.observacoes_criacao_simulada o
      join integracao_privada.efeitos_criacao_simulada e on e.id=o.grupo_evento_id
      where e.operacao_id=(reserva->>'operacao_id')::uuid;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if not public.marcar_indeterminada_criacao_integracao(escopo,(reserva->>'operacao_id')::uuid,worker,
      (reserva->>'lease_token')::uuid,'Resposta perdida') then
      raise exception 'Falha ao preservar criação indeterminada.';
    end if;
    reset role;
    if jsonb_typeof(reserva->'participantes')='array' then
      select grupo_evento_id into strict evento_criacao
        from integracao_privada.observacoes_criacao_simulada where id=prova;
      select p.lid into strict lid_observado from integracao_privada.participantes_simulados p
        where p.evento_id=evento_criacao and p.lid is not null;
      for cenario in 1..5 loop
        begin
          if cenario=1 then
            update integracao_privada.participantes_simulados p set administrador=false
              where p.evento_id=evento_criacao and p.administrador;
          elsif cenario=2 then
            delete from integracao_privada.participantes_simulados p
              where p.evento_id=evento_criacao and not p.administrador;
          elsif cenario=3 then
            update public.alunos set telefone='+558191000077'
              where id=(reserva->'participantes'->0->>'aluno_id')::uuid;
          elsif cenario=4 then
            delete from integracao_privada.participantes_simulados p
              where p.evento_id=evento_criacao and p.pn=reserva->'participantes'->0->>'jid';
          else
            update integracao_privada.participantes_simulados p set lid=lid_observado
              where p.evento_id<>evento_criacao and p.administrador;
          end if;
          execute 'set local role magika_simulador';
          prova_controlada := (integracao_privada.observar_criacao_simulada(
            escopo,(reserva->>'operacao_id')::uuid)->>'observacaoId')::uuid;
          execute 'set local role magika_integracao';
          perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
          esperado := case when cenario=4 then 'confirmado' else 'indeterminada' end;
          if public.reconciliar_criacao_integracao(escopo,(reserva->>'operacao_id')::uuid,prova_controlada)
              is distinct from esperado then
            raise exception 'Resultado incompatível no caso de criação controlada %.',cenario;
          end if;
          reset role;
          if (select count(*) from public.periodos_acesso p join public.grupos_whatsapp g on g.id=p.grupo_id
              where g.whatsapp_group_id='mg-int-'||(reserva->>'operacao_id')||'@g.us')
                <> (case when cenario=4 then 1 else 0 end) then
            raise exception 'Período indevido no caso de criação controlada %.',cenario;
          end if;
          if (select count(*) from public.grupos_whatsapp
              where whatsapp_group_id='mg-int-'||(reserva->>'operacao_id')||'@g.us' and autorizado)
                <> (case when cenario=4 then 1 else 0 end) then
            raise exception 'Autorização indevida no caso de criação controlada %.',cenario;
          end if;
          raise sqlstate 'P7140';
        exception when sqlstate 'P7140' then null;
        end;
      end loop;
    end if;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
    if public.reconciliar_criacao_integracao(escopo,(reserva->>'operacao_id')::uuid,gen_random_uuid()) is distinct from 'indeterminada'
      or public.reconciliar_criacao_integracao(escopo,(reserva->>'operacao_id')::uuid,prova) is distinct from 'confirmado'
      or public.reconciliar_criacao_integracao(escopo,(reserva->>'operacao_id')::uuid,prova) is distinct from 'confirmado' then
      raise exception 'Reconciliação de criação ou replay recusados.';
    end if;
    reset role;
    if not exists(select 1 from public.operacoes_criacao_grupo_whatsapp o
      where o.id=(reserva->>'operacao_id')::uuid and o.executor_integracao_lease_id=titular
        and o.resultado->'reconciliacao_administrativa'->>'administrador_id'=administrador::text) then
      raise exception 'Atribuição da reconciliação da criação indisponível.';
    end if;
  end loop;
  select grupo_whatsapp_id into strict grupo from public.operacoes_criacao_grupo_whatsapp where id=operacao;
  reserva := contexto->'criacao'->1;
  select grupo_whatsapp_id into strict grupo_remocao from public.operacoes_criacao_grupo_whatsapp
    where id=(reserva->>'operacao_id')::uuid;
  select t.id,t.curso_id,p.id as produto_id into strict turma from public.turmas t
    join public.produtos p on p.turma_id=t.id
    join public.operacoes_criacao_grupo_whatsapp o on o.turma_id=t.id where o.id=operacao;
  insert into public.alunos(nome,telefone,execucao_integracao_id)
    values ('Aluno adicional sintético','+558191000099',escopo) returning id into aluno;
  insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
    values (aluno,turma.curso_id,turma.id,turma.produto_id,'solicitada',escopo) returning id into matricula;
  insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
    values (aluno,matricula,turma.produto_id,1,'aprovado',escopo);
  select id into strict inclusao from public.operacoes_grupo_whatsapp
    where aluno_id=aluno and grupo_id=grupo and acao='adicionar';
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  select lease_token into strict credencial from public.reivindicar_inclusao_integracao(escopo,worker,inclusao);
  inclusao_lease := credencial;
  if not public.transicionar_inclusao_integracao(escopo,inclusao,worker,credencial,'autorizar',pn)
    or not public.transicionar_inclusao_integracao(escopo,inclusao,worker,credencial,'iniciar',pn) then
    raise exception 'Marcador de inclusão indisponível.';
  end if;
  reset role;
  select t.id,t.curso_id into strict turma from public.turmas t
    join public.operacoes_criacao_grupo_whatsapp o on o.turma_id=t.id where o.id=(reserva->>'operacao_id')::uuid;
  insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
    values (turma.curso_id,turma.id,'Renovação sintética','periodo_acesso',30,escopo) returning id into produto_renovacao;
  for aluno_reservado in select value from jsonb_array_elements(reserva->'participantes') loop
    aluno := (aluno_reservado->>'aluno_id')::uuid;
    pn_remocao := aluno_reservado->>'jid';
    select p.id,p.termina_em into strict periodo_original,vencimento_original from public.periodos_acesso p
      where p.aluno_id=aluno and p.grupo_id=grupo_remocao;
    update public.periodos_acesso set inicio_em=clock_timestamp()-interval '31 days',
      termina_em=clock_timestamp()-interval '1 day' where id=periodo_original;
    update public.participacoes_grupo set status='remocao_pendente' where aluno_id=aluno and grupo_id=grupo_remocao;
    insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,agendada_para,execucao_integracao_id)
      values (aluno,grupo_remocao,'remover','pendente',now(),escopo) returning id into remocao;
    execute 'set local role magika_integracao';
    select lease_token into strict credencial from public.reivindicar_remocao_integracao(escopo,worker,remocao);
    if not public.transicionar_remocao_integracao(escopo,remocao,worker,credencial,'autorizar',pn_remocao)
      or not public.transicionar_remocao_integracao(escopo,remocao,worker,credencial,'iniciar',pn_remocao) then
      raise exception 'Marcador de remoção indisponível.';
    end if;
    reset role;
    pagamento_novo := null;
    if jsonb_array_length(remocoes)=0 then
      insert into public.pagamentos(aluno_id,grupo_id,produto_id,valor,status,execucao_integracao_id)
        values (aluno,grupo_remocao,produto_renovacao,1,'aprovado',escopo) returning id into pagamento_novo;
      if not exists (select 1 from public.operacoes_grupo_whatsapp
        where id=remocao and mutacao_pagamento_conflitante=pagamento_novo) then
        raise exception 'Trigger do pagamento não registrou conflito após o marcador.';
      end if;
    else
      -- Modela a mudança de vigência percebida depois do marcador.
      update public.periodos_acesso set termina_em=vencimento_original where id=periodo_original;
    end if;
    remocoes := remocoes || jsonb_build_array(jsonb_build_object('operacao',remocao,'lease',credencial,
      'pn',pn_remocao,'pagamento',pagamento_novo,'periodo',periodo_original,'vencimento',vencimento_original));
  end loop;
  update auditoria_transporte.contexto set dados=dados || jsonb_build_object(
    'inclusao',inclusao,'inclusaoLease',inclusao_lease,'remocoes',remocoes,'participanteIncluido',pn
  );
end
$$;
commit;
