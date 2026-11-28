begin;

create function pg_temp.confirmar_inclusao_fixture(
  execucao uuid, operacao uuid, worker uuid, grupo_jid text
) returns uuid language plpgsql as $$
declare
  lease uuid;
  periodo uuid;
  replay uuid;
  pn constant text := '558191000001@s.whatsapp.net';
  evidencia jsonb := jsonb_build_object('execucao_id',execucao,'operacao_id',operacao,
    'grupo_jid',grupo_jid,'participante_jid',pn,
    'consulta_whatsapp_confirmada',true,'membro_encontrado',true,'consulta_posterior_confirmada',true);
begin
  select lease_token into strict lease from public.reivindicar_inclusao_integracao(execucao,worker,operacao);
  if not public.transicionar_inclusao_integracao(execucao,operacao,worker,lease,'autorizar',pn)
    or not public.transicionar_inclusao_integracao(execucao,operacao,worker,lease,'iniciar',pn)
    or not public.transicionar_inclusao_integracao(execucao,operacao,worker,lease,'retorno') then
    raise exception 'Protocolo de inclusão de fixture falhou';
  end if;
  select periodo_acesso_id into strict periodo
    from public.confirmar_inclusao_integracao(execucao,operacao,worker,lease,null,evidencia);
  select periodo_acesso_id into strict replay
    from public.confirmar_inclusao_integracao(execucao,operacao,worker,lease,null,evidencia);
  if periodo is null or replay is distinct from periodo then raise exception 'Replay divergente'; end if;
  return periodo;
end;
$$;

do $$
declare
  administrador uuid := gen_random_uuid();
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  executor_a uuid := gen_random_uuid();
  executor_b uuid := gen_random_uuid();
  executor_id uuid;
  inclusao uuid;
  inclusao_a uuid;
  lease_inclusao uuid;
  recibo_inclusao record;
  evidencia_inclusao jsonb;
  grupo_jid text;
  aluno_sem_base uuid;
  aluno_renovacao uuid;
  pagamento_renovacao uuid;
  operacao_renovacao uuid;
  periodo_renovacao uuid;
  periodo_encadeado uuid;
  operacao_reinsercao uuid;
  fim_original timestamptz;
  escopo uuid;
  aluno uuid;
  curso uuid;
  turma uuid;
  produto uuid;
  produto_renovacao uuid;
  matricula uuid;
  grupo uuid;
  pagamento uuid;
  renovacao uuid;
  matricula_a uuid;
  turma_a uuid;
  grupo_a uuid;
  tabela text;
  violacao text;
  consumidor uuid := gen_random_uuid();
  notificacao uuid;
  notificacao_operacional uuid;
  notificacoes_integracao uuid[] := array[]::uuid[];
  lease uuid := gen_random_uuid();
  periodo uuid;
  periodo_a uuid;
  periodo_b uuid;
  notificacao_a uuid;
  lease_notificacao_a uuid;
  notificacao_falha uuid;
  notificacao_tardia uuid;
  lease_notificacao_falha uuid;
  lease_notificacao_tardia uuid;
  indice integer := 0;
begin
  insert into auth.users(id) values (administrador),(executor_a),(executor_b);
  insert into integracao_privada.identidades(usuario_id, papel)
    values (administrador, 'administrador'),(executor_a,'executor'),(executor_b,'executor');
  insert into integracao_privada.execucoes(id, nome, status, criada_por)
    values (a, 'A', 'ativa', administrador), (b, 'B', 'ativa', administrador);
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values (a,executor_a,administrador,now()+interval '1 hour'),
           (b,executor_b,administrador,now()+interval '1 hour');

  foreach tabela in array array[
    'alunos', 'cursos', 'turmas', 'produtos', 'matriculas', 'pagamentos',
    'grupos_whatsapp', 'turmas_grupos_whatsapp', 'participacoes_grupo', 'operacoes_grupo_whatsapp',
    'notificacoes', 'periodos_acesso'
  ] loop
    execute format('alter table public.%I drop constraint integracao_bloqueada', tabela);
  end loop;

  foreach escopo in array array[a,b,null::uuid] loop
    indice := indice + 1;
    insert into public.alunos(nome, telefone, execucao_integracao_id)
      values ('Aluno sintético','+558191000001',escopo) returning id into aluno;
    insert into public.cursos(nome, formato, execucao_integracao_id) values ('Curso sintético', 'turma', escopo) returning id into curso;
    insert into public.turmas(curso_id,nome,inicio_em,execucao_integracao_id)
      values (curso,'Turma sintética',now(),escopo) returning id into turma;
    insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
      values (curso,turma,'Matrícula','matricula_turma',30,escopo) returning id into produto;
    insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
      values (curso,turma,'Renovação','periodo_acesso',30,escopo) returning id into produto_renovacao;
    insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
      values (aluno,curso,turma,produto,'solicitada',escopo) returning id into matricula;
    insert into public.grupos_whatsapp(turma_id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao,execucao_integracao_id)
      values (turma,'Grupo sintético',case when escopo is null then '12036300000000900' || indice || '@g.us'
        else 'mg-int-' || gen_random_uuid()::text || '@g.us' end,true,true,true,'operacao_controlada',escopo)
      returning id into grupo;
    insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,execucao_integracao_id)
      values (turma,grupo,escopo);

    insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
      values (aluno,matricula,produto,10,'aprovado',escopo) returning id into pagamento;
    insert into public.pagamentos(aluno_id,grupo_id,produto_id,valor,status,execucao_integracao_id)
      values (aluno,grupo,produto_renovacao,10,'aprovado',escopo) returning id into renovacao;
    if not exists (select 1 from public.matriculas where id = matricula and status = 'ativa')
      or not exists (select 1 from public.participacoes_grupo
        where aluno_id = aluno and grupo_id = grupo and execucao_integracao_id is not distinct from escopo)
      or (select count(*) from public.operacoes_grupo_whatsapp
        where pagamento_id in (pagamento, renovacao) and execucao_integracao_id is not distinct from escopo) <> 2 then
      raise exception 'Pagamento não propagou escopo, índice %', indice;
    end if;

    if escopo is not null then
      select whatsapp_group_id into grupo_jid from public.grupos_whatsapp where id=grupo;
      select id into strict inclusao from public.operacoes_grupo_whatsapp
        where pagamento_id=pagamento and execucao_integracao_id=escopo;
      executor_id := case when escopo=a then executor_a else executor_b end;
      execute 'set local role magika_integracao';
      perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_id,'role','magika_integracao')::text,true);
      if escopo=b then
        begin
          perform public.reivindicar_inclusao_integracao(b,consumidor,inclusao_a);
          raise exception 'B aceitou a inclusão de A';
        exception when raise_exception then
          if sqlerrm <> 'Operacao de inclusao nao encontrada.' then raise; end if;
        end;
      end if;
      select lease_token into strict lease_inclusao
      from public.reivindicar_inclusao_integracao(escopo,consumidor,inclusao);
      if lease_inclusao is null then
        raise exception 'Executor não reivindicou a primeira concessão no próprio escopo';
      end if;
      if escopo=a then
        if not public.finalizar_inclusao_integracao(a,inclusao,consumidor,lease_inclusao,'falha','Fixture','{}',0) then
          raise exception 'Finalização de inclusão pré-marcador não foi registrada';
        end if;
        select lease_token into strict lease_inclusao
        from public.reivindicar_inclusao_integracao(a,consumidor,inclusao);
      end if;
      if not public.transicionar_inclusao_integracao(escopo,inclusao,consumidor,lease_inclusao,'autorizar','558191000001@s.whatsapp.net')
        or not public.transicionar_inclusao_integracao(escopo,inclusao,consumidor,lease_inclusao,'iniciar','558191000001@s.whatsapp.net')
        or not public.transicionar_inclusao_integracao(escopo,inclusao,consumidor,lease_inclusao,'retorno') then
        raise exception 'Protocolo autenticado de inclusão falhou';
      end if;
      evidencia_inclusao := jsonb_build_object('execucao_id',escopo,'operacao_id',inclusao,
        'grupo_jid',grupo_jid,'participante_jid','558191000001@s.whatsapp.net',
        'consulta_whatsapp_confirmada',true,'membro_encontrado',true,'consulta_posterior_confirmada',true);
      begin
        perform public.confirmar_inclusao_integracao(
          escopo,inclusao,consumidor,lease_inclusao,null,evidencia_inclusao||jsonb_build_object('execucao_id',administrador));
        raise exception 'Confirmação de inclusão aceitou evidência de outra execução';
      exception when insufficient_privilege then null;
      end;
      select * into strict recibo_inclusao from public.confirmar_inclusao_integracao(
        escopo,inclusao,consumidor,lease_inclusao,null,evidencia_inclusao);
      if recibo_inclusao.periodo_acesso_id is null or not exists (
        select 1 from public.confirmar_inclusao_integracao(
          escopo,inclusao,consumidor,lease_inclusao,null,evidencia_inclusao)
        where periodo_acesso_id=recibo_inclusao.periodo_acesso_id
      ) then raise exception 'Confirmação de inclusão ou replay falhou'; end if;
      reset role;
      if (select executor_integracao_lease_id from public.operacoes_grupo_whatsapp where id=inclusao)
        is distinct from executor_id then
        raise exception 'Reivindicação de inclusão não persistiu a identidade';
      end if;
      if escopo=a then inclusao_a := inclusao; end if;

      if escopo=b then
        select id into strict operacao_renovacao from public.operacoes_grupo_whatsapp
          where pagamento_id=renovacao and execucao_integracao_id=b;
        execute 'set local role magika_integracao';
        select lease_token into strict lease_inclusao
          from public.reivindicar_inclusao_integracao(b,consumidor,operacao_renovacao);
        if not public.transicionar_inclusao_integracao(b,operacao_renovacao,consumidor,lease_inclusao,'autorizar','558191000001@s.whatsapp.net')
          or not public.transicionar_inclusao_integracao(b,operacao_renovacao,consumidor,lease_inclusao,'iniciar','558191000001@s.whatsapp.net') then
          raise exception 'Marcador de inclusão de B não foi registrado';
        end if;
        begin
          perform public.finalizar_inclusao_integracao(b,operacao_renovacao,consumidor,lease_inclusao,'falha','Fixture','{}',0);
          raise exception 'Inclusão após marcador voltou à fila';
        exception when raise_exception then
          if sqlerrm <> 'Mutacao iniciada exige confirmacao ou reconciliacao.' then raise; end if;
        end;
        if not public.finalizar_inclusao_integracao(b,operacao_renovacao,consumidor,lease_inclusao,'indeterminada','Fixture','{}')
          or not public.transicionar_inclusao_integracao(b,operacao_renovacao,consumidor,lease_inclusao,'retorno') then
          raise exception 'Inclusão indeterminada perdeu retorno do titular';
        end if;
        reset role;
      end if;

      if escopo=a then
        select termina_em into strict fim_original from public.periodos_acesso
          where id=recibo_inclusao.periodo_acesso_id;
        insert into public.alunos(nome,telefone,execucao_integracao_id)
          values ('Renovação sem base','+558191000001',a) returning id into aluno_sem_base;
        foreach aluno_renovacao in array array[aluno,aluno_sem_base] loop
          insert into public.pagamentos(aluno_id,grupo_id,produto_id,valor,status,execucao_integracao_id)
            values (aluno_renovacao,grupo,produto_renovacao,10,'aprovado',a) returning id into pagamento_renovacao;
          select id into strict operacao_renovacao from public.operacoes_grupo_whatsapp
            where pagamento_id=pagamento_renovacao and execucao_integracao_id=a and tipo_concessao='renovacao';
          execute 'set local role magika_integracao';
          periodo_renovacao := pg_temp.confirmar_inclusao_fixture(a,operacao_renovacao,consumidor,grupo_jid);
          reset role;
          if aluno_renovacao=aluno then
            periodo_encadeado := periodo_renovacao;
            if not exists (select 1 from public.periodos_acesso where id=periodo_encadeado
              and renovado_de=recibo_inclusao.periodo_acesso_id and inicio_em=fim_original and execucao_integracao_id=a) then
              raise exception 'Renovação com vigência perdeu o encadeamento';
            end if;
          elsif not exists (select 1 from public.periodos_acesso where id=periodo_renovacao
            and renovado_de is null and execucao_integracao_id=a) then
            raise exception 'Renovação sem base criou predecessor';
          end if;
        end loop;

        insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,tipo_concessao,periodo_origem_id,execucao_integracao_id)
          values (aluno,grupo,'adicionar','reinsercao',periodo_encadeado,a) returning id into operacao_reinsercao;
        execute 'set local role magika_integracao';
        if exists(select 1 from public.reivindicar_inclusao_integracao(a,consumidor,operacao_reinsercao)) then
          raise exception 'Reinserção com período futuro recebeu lease';
        end if;
        reset role;
        insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,tipo_concessao,periodo_origem_id,execucao_integracao_id)
          values (aluno,grupo,'adicionar','reinsercao',recibo_inclusao.periodo_acesso_id,a) returning id into operacao_reinsercao;
        execute 'set local role magika_integracao';
        periodo_renovacao := pg_temp.confirmar_inclusao_fixture(a,operacao_reinsercao,consumidor,grupo_jid);
        reset role;
        if periodo_renovacao is distinct from recibo_inclusao.periodo_acesso_id
          or (select termina_em from public.periodos_acesso where id=periodo_renovacao) is distinct from fim_original
          or (select count(*) from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo) <> 2 then
          raise exception 'Reinserção mudou vigência ou gerou novo período';
        end if;
        raise notice 'Renovação autenticada com e sem base, replay e reinserção vigente/futura verificados.';
      end if;
    end if;

    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,execucao_integracao_id)
      values (aluno,grupo,now()-interval '2 days',now()-interval '1 day',escopo)
      returning id into periodo;
    if escopo=a then periodo_a := periodo; elsif escopo=b then periodo_b := periodo; end if;
    insert into public.notificacoes(aluno_id,grupo_id,periodo_acesso_id,tipo,canal,status,chave_evento,mensagem,execucao_integracao_id)
      values (aluno,grupo,periodo,'mensagem_manual','whatsapp','pendente',gen_random_uuid()::text,'Fixture',escopo)
      returning id into notificacao;
    if escopo is null then
      notificacao_operacional := notificacao;
    else
      notificacoes_integracao := array_append(notificacoes_integracao,notificacao);
    end if;

    if indice = 1 then
      matricula_a := matricula;
      turma_a := turma;
      grupo_a := grupo;
    elsif indice = 2 then
      begin
        insert into public.pagamentos(aluno_id,matricula_id,valor,execucao_integracao_id)
          values (aluno,matricula_a,10,b);
        raise exception 'Pagamento de B aceitou matrícula de A';
      exception when foreign_key_violation then
        get stacked diagnostics violacao = constraint_name;
        if violacao <> 'escopo_matricula_id' then raise; end if;
      end;
      begin
        insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo,execucao_integracao_id)
          values (turma_a,grupo,false,b);
        raise exception 'Grupo de B aceitou turma de A';
      exception when foreign_key_violation then
        get stacked diagnostics violacao = constraint_name;
        if violacao <> 'escopo_turma_id' then raise; end if;
      end;
      begin
        insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo,execucao_integracao_id)
          values (turma,grupo_a,false,b);
        raise exception 'Turma de B aceitou grupo de A';
      exception when foreign_key_violation then
        get stacked diagnostics violacao = constraint_name;
        if violacao <> 'escopo_grupo_whatsapp_id' then raise; end if;
      end;
    end if;
  end loop;

  perform public.gerar_notificacoes_automaticas();
  if exists (select 1 from public.periodos_acesso
    where id in (periodo_a,periodo_b) and status <> 'ativo')
    or (select status from public.periodos_acesso where id = periodo) <> 'vencido'
    or not exists (select 1 from public.notificacoes
      where periodo_acesso_id = periodo and tipo = 'acesso_vencido' and execucao_integracao_id is null) then
    raise exception 'Processamento de vencimento atravessou escopos ou não processou produção';
  end if;

  update public.notificacoes set status='processando',worker_id=consumidor,lease_token=lease,
    lease_expires_at=now()+interval '5 minutes'
    where id=notificacoes_integracao[1];
  if public.iniciar_envio_notificacao(notificacoes_integracao[1],consumidor,lease)
    or public.marcar_notificacao_com_falha(notificacoes_integracao[1],'Fixture',300,consumidor,lease) then
    raise exception 'Transição operacional aceitou UUID e lease de integração';
  end if;
  update public.notificacoes set envio_iniciado_em=now(),lease_expires_at=now()-interval '1 minute'
    where id=notificacoes_integracao[1];
  if public.marcar_notificacao_enviada(notificacoes_integracao[1],'Fixture',consumidor,lease)
    or public.marcar_notificacao_indeterminada(notificacoes_integracao[1],'Fixture',consumidor,lease) then
    raise exception 'Conclusão operacional aceitou UUID e lease de integração';
  end if;
  if (select count(*) from public.reivindicar_notificacoes(100,consumidor,600)
    where notificacao_id = notificacao_operacional) <> 1
    or exists (select 1 from public.notificacoes
      where id=notificacoes_integracao[2] and status <> 'pendente')
    or exists (select 1 from public.notificacoes
      where id=notificacoes_integracao[1] and (status <> 'processando' or lease_token is distinct from lease)) then
    raise exception 'Reivindicação operacional alcançou fixture ou deixou de reivindicar o controle';
  end if;

  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
  if public.proxima_compensacao_integracao(a) is not null then
    raise exception 'Selecionada operação sem remoção compensável';
  end if;
  perform public.gerar_notificacoes_automaticas_integracao(a);
  select notificacao_id,lease_token into strict notificacao_a,lease_notificacao_a
  from public.reivindicar_notificacoes_integracao(a,100,consumidor,600)
  where tipo='acesso_vencido';
  if not public.transicionar_notificacao_integracao(a,notificacao_a,consumidor,lease_notificacao_a,'iniciar') then
    raise exception 'Marcador de notificação de A falhou';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_b,'role','magika_integracao')::text,true);
  if public.transicionar_notificacao_integracao(b,notificacao_a,consumidor,lease_notificacao_a,'retorno') then
    raise exception 'Executor de B registrou retorno da notificação de A';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
  if not public.transicionar_notificacao_integracao(a,notificacao_a,consumidor,lease_notificacao_a,'retorno')
    or not public.transicionar_notificacao_integracao(a,notificacao_a,consumidor,lease_notificacao_a,'confirmar') then
    raise exception 'Retorno ou confirmação de notificação de A falhou';
  end if;
  reset role;
  if not exists (select 1 from public.notificacoes where id=notificacao_a and periodo_acesso_id=periodo_a
    and execucao_integracao_id=a and status='enviada' and id_externo='mg-int-notificacao-'||notificacao_a::text)
    or (select status from public.periodos_acesso where id=periodo_b) is distinct from 'ativo' then
    raise exception 'Geração ou envio de notificação atravessou escopos';
  end if;
  insert into public.notificacoes(aluno_id,grupo_id,tipo,canal,chave_evento,execucao_integracao_id)
    select aluno_id,grupo_id,'mensagem_manual','whatsapp',gen_random_uuid()::text,a
    from public.notificacoes where id=notificacao_a returning id into notificacao_falha;
  insert into public.notificacoes(aluno_id,grupo_id,tipo,canal,chave_evento,execucao_integracao_id)
    select aluno_id,grupo_id,'mensagem_manual','whatsapp',gen_random_uuid()::text,a
    from public.notificacoes where id=notificacao_a returning id into notificacao_tardia;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
  for recibo_inclusao in select notificacao_id,lease_token from public.reivindicar_notificacoes_integracao(a,100,consumidor,600) loop
    if recibo_inclusao.notificacao_id=notificacao_falha then lease_notificacao_falha := recibo_inclusao.lease_token;
    elsif recibo_inclusao.notificacao_id=notificacao_tardia then lease_notificacao_tardia := recibo_inclusao.lease_token; end if;
  end loop;
  if not public.transicionar_notificacao_integracao(a,notificacao_falha,consumidor,lease_notificacao_falha,'falha','Fixture')
    or not public.transicionar_notificacao_integracao(a,notificacao_tardia,consumidor,lease_notificacao_tardia,'iniciar')
    or public.transicionar_notificacao_integracao(a,notificacao_tardia,consumidor,lease_notificacao_tardia,'falha','Fixture')
    or not public.transicionar_notificacao_integracao(a,notificacao_tardia,consumidor,lease_notificacao_tardia,'indeterminada','Fixture') then
    raise exception 'Notificação não distinguiu falha pré-marcador de resultado indeterminado';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
  perform public.revogar_executor_integracao(a,executor_a,'fixture');
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_a,'role','magika_integracao')::text,true);
  if not public.transicionar_notificacao_integracao(a,notificacao_tardia,consumidor,lease_notificacao_tardia,'retorno') then
    raise exception 'Notificação perdeu retorno do titular após revogação';
  end if;
  begin
    perform public.transicionar_notificacao_integracao(a,notificacao_tardia,consumidor,lease_notificacao_tardia,'confirmar');
    raise exception 'Retorno excepcional autorizou confirmação após revogação';
  exception when insufficient_privilege then null;
  end;
  reset role;
  if not exists (select 1 from public.notificacoes where id=notificacao_tardia
    and status='resultado_indeterminado' and retorno_integracao_em is not null and lease_token is null) then
    raise exception 'Evidência histórica da notificação foi perdida';
  end if;
  raise notice 'Triggers reais propagaram o escopo de A, B e produção; I15 e I17 rejeitados pelas FKs esperadas.';
  raise notice 'Vencimentos, reivindicação, lease vencido e transições de notificação preservaram A e B.';
end;
$$;

rollback;
