-- Regressao da criacao automatica e autorizacao apos comprovacao do primeiro aluno.
-- Executar somente no PostgreSQL LOCAL isolado, depois das duas migrations pendentes.
-- Preferir o runner database/tests/run_regressao_local.ps1.
-- Todas as evidencias externas sao simuladas; nenhum WhatsApp e acessado.
-- O script termina com ROLLBACK.

begin;

do $tests$
declare
  v_aluno uuid := pg_catalog.gen_random_uuid();
  v_curso uuid := pg_catalog.gen_random_uuid();
  v_turma uuid := pg_catalog.gen_random_uuid();
  v_produto uuid := pg_catalog.gen_random_uuid();
  v_matricula uuid := pg_catalog.gen_random_uuid();
  v_pagamento uuid := pg_catalog.gen_random_uuid();
  v_worker uuid := pg_catalog.gen_random_uuid();
  v_reserva record;
  v_primeiro record;
  v_grupo_id uuid;
  v_operacao_status text;
  v_autorizado boolean;
  v_modo text;
  v_disponivel boolean;
  v_autorizado_em timestamptz;
  v_count integer;
  v_jid text := '120363099999999999@g.us';
begin
  insert into public.alunos(id, nome, telefone)
  values (v_aluno, 'TESTE CRIACAO GRUPO', '81999990001');

  insert into public.cursos(id, nome, formato)
  values (v_curso, 'CURSO TESTE CRIACAO', 'turma');

  insert into public.turmas(
    id, curso_id, nome, data_inicio, data_fim, status, inicio_em, fuso_horario
  ) values (
    v_turma, v_curso, 'Turma teste criacao',
    current_date + 1, current_date + 31, 'planejada',
    pg_catalog.now() + interval '1 day', 'America/Recife'
  );

  insert into public.produtos(
    id, curso_id, turma_id, nome, tipo, preco, duracao_dias
  ) values (
    v_produto, v_curso, v_turma, 'Produto teste criacao',
    'matricula_turma', 10, 30
  );

  insert into public.matriculas(
    id, aluno_id, curso_id, turma_id, produto_id, status
  ) values (
    v_matricula, v_aluno, v_curso, v_turma, v_produto, 'solicitada'
  );

  insert into public.pagamentos(
    id, aluno_id, produto_id, matricula_id, valor, status, provedor,
    duracao_dias_contratada
  ) values (
    v_pagamento, v_aluno, v_produto, v_matricula, 10, 'aprovado',
    'manual', 30
  );

  if (select status from public.matriculas where id = v_matricula) <> 'ativa' then
    raise exception 'FALHA: pagamento aprovado nao ativou a matricula de teste.';
  end if;

  select * into v_reserva
  from public.reservar_criacao_grupo_whatsapp(v_turma, v_worker, 240);

  if v_reserva.status <> 'reserva_adquirida'
     or v_reserva.operacao_id is null
     or v_reserva.lease_token is null
     or v_reserva.primeiro_aluno_id <> v_aluno then
    raise exception 'FALHA: reserva de criacao nao selecionou o primeiro aluno elegivel.';
  end if;

  select * into v_primeiro
  from public.validar_primeiro_aluno_criacao_grupo_whatsapp(
    v_reserva.operacao_id, v_worker, v_reserva.lease_token
  );

  if v_primeiro.aluno_id <> v_aluno
     or v_primeiro.jid <> '5581999990001@s.whatsapp.net' then
    raise exception 'FALHA: validacao do primeiro participante retornou dados inesperados.';
  end if;

  if not public.marcar_inicio_criacao_grupo_whatsapp(
    v_reserva.operacao_id, v_worker, v_reserva.lease_token
  ) then
    raise exception 'FALHA: inicio da chamada externa nao foi registrado.';
  end if;

  if not public.registrar_grupo_criado_whatsapp(
    v_reserva.operacao_id, v_worker, v_reserva.lease_token, v_jid
  ) then
    raise exception 'FALHA: JID do grupo criado nao foi registrado.';
  end if;

  v_grupo_id := public.confirmar_criacao_grupo_whatsapp(
    v_reserva.operacao_id,
    v_worker,
    v_reserva.lease_token,
    pg_catalog.jsonb_build_object(
      'consulta_conclusiva', true,
      'participante_inicial_confirmado', true,
      'grupo_jid', v_jid,
      'aluno_id', v_aluno::text,
      'quantidade_participantes', 1
    )
  );

  select g.autorizado, g.modo_operacao, g.disponivel_no_whatsapp, g.autorizado_em
    into v_autorizado, v_modo, v_disponivel, v_autorizado_em
  from public.grupos_whatsapp g
  where g.id = v_grupo_id;

  if not found
     or v_autorizado is not true
     or v_modo <> 'operacao_controlada'
     or v_disponivel is not true
     or v_autorizado_em is null then
    raise exception 'FALHA: grupo confirmado nao recebeu autorizacao operacional automatica.';
  end if;

  if not exists (
    select 1 from public.turmas_grupos_whatsapp
    where turma_id = v_turma
      and grupo_whatsapp_id = v_grupo_id
      and ativo = true
  ) then
    raise exception 'FALHA: grupo criado nao foi vinculado ativamente a turma.';
  end if;

  select status into v_operacao_status
  from public.operacoes_criacao_grupo_whatsapp
  where id = v_reserva.operacao_id
    and grupo_whatsapp_id = v_grupo_id;

  if v_operacao_status is distinct from 'concluida' then
    raise exception 'FALHA: operacao de criacao nao foi concluida.';
  end if;

  select count(*) into v_count
  from public.operacoes_grupo_whatsapp
  where pagamento_id = v_pagamento
    and aluno_id = v_aluno
    and grupo_id = v_grupo_id
    and acao = 'adicionar'
    and tipo_concessao = 'primeira_concessao'
    and status = 'pendente';

  if v_count <> 1 then
    raise exception 'FALHA: primeiro aluno nao foi colocado na fila de confirmacao de acesso.';
  end if;

  raise notice 'APROVADO: grupo criado, primeiro aluno comprovado, autorizacao automatica e fila de concessao criada.';
end;
$tests$;


-- 2. Expiracao do lease de criacao: retry seguro antes da chamada externa;
-- depois do inicio, a operacao fica indeterminada e nao pode ser repetida.
do $lease_tests$
declare
  v_aluno uuid := pg_catalog.gen_random_uuid();
  v_curso uuid := pg_catalog.gen_random_uuid();
  v_turma uuid := pg_catalog.gen_random_uuid();
  v_produto uuid := pg_catalog.gen_random_uuid();
  v_matricula uuid := pg_catalog.gen_random_uuid();
  v_pagamento uuid := pg_catalog.gen_random_uuid();
  v_worker_a uuid := pg_catalog.gen_random_uuid();
  v_worker_b uuid := pg_catalog.gen_random_uuid();
  v_worker_c uuid := pg_catalog.gen_random_uuid();
  v_primeira record;
  v_segunda record;
  v_terceira record;
  v_status text;
  v_ok boolean;
  v_count integer;
begin
  insert into public.alunos(id, nome, telefone)
  values (v_aluno, 'TESTE LEASE CRIACAO', '81999990002');

  insert into public.cursos(id, nome, formato)
  values (v_curso, 'CURSO TESTE LEASE', 'turma');

  insert into public.turmas(
    id, curso_id, nome, data_inicio, data_fim, status, inicio_em, fuso_horario
  ) values (
    v_turma, v_curso, 'Turma teste lease',
    current_date + 1, current_date + 31, 'planejada',
    pg_catalog.now() + interval '1 day', 'America/Recife'
  );

  insert into public.produtos(
    id, curso_id, turma_id, nome, tipo, preco, duracao_dias
  ) values (
    v_produto, v_curso, v_turma, 'Produto teste lease',
    'matricula_turma', 10, 30
  );

  insert into public.matriculas(
    id, aluno_id, curso_id, turma_id, produto_id, status
  ) values (
    v_matricula, v_aluno, v_curso, v_turma, v_produto, 'solicitada'
  );

  insert into public.pagamentos(
    id, aluno_id, produto_id, matricula_id, valor, status, provedor,
    duracao_dias_contratada
  ) values (
    v_pagamento, v_aluno, v_produto, v_matricula, 10, 'aprovado',
    'manual', 30
  );

  select * into v_primeira
  from public.reservar_criacao_grupo_whatsapp(v_turma, v_worker_a, 30);

  if v_primeira.status <> 'reserva_adquirida' then
    raise exception 'FALHA: primeira reserva do lease nao foi adquirida.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set lease_expires_at = pg_catalog.now() - interval '1 second'
  where id = v_primeira.operacao_id
    and chamada_externa_iniciada_em is null;

  select * into v_segunda
  from public.reservar_criacao_grupo_whatsapp(v_turma, v_worker_b, 30);

  if v_segunda.status <> 'reserva_adquirida'
     or v_segunda.operacao_id = v_primeira.operacao_id then
    raise exception 'FALHA: lease expirado antes da chamada externa nao permitiu nova reserva segura.';
  end if;

  select status into v_status
  from public.operacoes_criacao_grupo_whatsapp
  where id = v_primeira.operacao_id;

  if v_status <> 'falha' then
    raise exception 'FALHA: operacao antiga nao foi marcada como falha recuperavel.';
  end if;

  v_ok := public.marcar_inicio_criacao_grupo_whatsapp(
    v_primeira.operacao_id, v_worker_a, v_primeira.lease_token
  );
  if v_ok then
    raise exception 'FALHA: worker antigo conseguiu iniciar chamada com lease expirado.';
  end if;

  if not public.marcar_inicio_criacao_grupo_whatsapp(
    v_segunda.operacao_id, v_worker_b, v_segunda.lease_token
  ) then
    raise exception 'FALHA: worker B nao conseguiu registrar inicio da chamada externa.';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set lease_expires_at = pg_catalog.now() - interval '1 second'
  where id = v_segunda.operacao_id
    and chamada_externa_iniciada_em is not null;

  select * into v_terceira
  from public.reservar_criacao_grupo_whatsapp(v_turma, v_worker_c, 30);

  if v_terceira.status <> 'indeterminada'
     or v_terceira.operacao_id <> v_segunda.operacao_id then
    raise exception 'FALHA: lease expirado apos chamada externa nao ficou indeterminado.';
  end if;

  v_ok := public.registrar_grupo_criado_whatsapp(
    v_segunda.operacao_id, v_worker_b, v_segunda.lease_token,
    '120363099999999998@g.us'
  );
  if v_ok then
    raise exception 'FALHA: worker antigo conseguiu registrar grupo apos lease expirar.';
  end if;

  select count(*) into v_count
  from public.operacoes_criacao_grupo_whatsapp
  where turma_id = v_turma;

  if v_count <> 2 then
    raise exception 'FALHA: expiracao criou operacoes adicionais ou duplicadas.';
  end if;

  raise notice 'APROVADO: lease de criacao expirado antes da chamada permite retry; apos inicio exige reconciliacao e rejeita worker antigo.';
end;
$lease_tests$;

rollback;
