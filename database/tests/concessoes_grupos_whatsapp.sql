-- Testes de regressao das migrations de concessao e operacao de grupos.
-- Executar SOMENTE no PostgreSQL LOCAL isolado.
-- database/tests/schema_base_supabase.sql ja reproduz o schema apos as sete migrations aplicadas.
-- Aplicar sobre esse snapshot, nesta ordem, somente as duas migrations pendentes:
--   20261117220000_criacao_grupo_whatsapp_por_turma.sql
--   20261117235959_concessoes_confirmacao_reconciliacao_v2.sql
-- O runner database/tests/run_regressao_local.ps1 prepara o banco e executa a suite.
--
-- O script cria fixtures dentro de uma unica transacao e termina com ROLLBACK.
-- Nao conecta ao WhatsApp. As evidencias abaixo simulam respostas ja verificadas
-- por um operador/adaptador; nao substituem testes reais do Baileys.
--
-- Execucao sugerida (PowerShell):
--   $env:MAGIKA_LOCAL_DATABASE_URL = "postgresql://postgres:<senha-local>@127.0.0.1:55432/magika_auditoria"
--   psql $env:MAGIKA_LOCAL_DATABASE_URL -v ON_ERROR_STOP=1 -f database/tests/concessoes_grupos_whatsapp.sql
-- Nunca use a URL do Supabase neste teste.

begin;

do $tests$
declare
  v_aluno uuid  := pg_catalog.gen_random_uuid();
  v_curso uuid  := pg_catalog.gen_random_uuid();

  v_turma_futura uuid  := pg_catalog.gen_random_uuid();
  v_turma_iniciada uuid  := pg_catalog.gen_random_uuid();
  v_turma_renovacao uuid  := pg_catalog.gen_random_uuid();
  v_turma_expirada uuid  := pg_catalog.gen_random_uuid();
  v_turma_remocao uuid  := pg_catalog.gen_random_uuid();
  v_turma_timeout uuid  := pg_catalog.gen_random_uuid();

  v_produto_futuro uuid  := pg_catalog.gen_random_uuid();
  v_produto_iniciado uuid  := pg_catalog.gen_random_uuid();
  v_produto_renovacao uuid  := pg_catalog.gen_random_uuid();
  v_produto_expirado uuid  := pg_catalog.gen_random_uuid();
  v_produto_remocao uuid  := pg_catalog.gen_random_uuid();
  v_produto_timeout uuid  := pg_catalog.gen_random_uuid();

  v_grupo_futuro uuid  := pg_catalog.gen_random_uuid();
  v_grupo_iniciado uuid  := pg_catalog.gen_random_uuid();
  v_grupo_renovacao uuid  := pg_catalog.gen_random_uuid();
  v_grupo_remocao uuid  := pg_catalog.gen_random_uuid();
  v_grupo_timeout uuid  := pg_catalog.gen_random_uuid();
  v_grupo_reinsercao uuid  := pg_catalog.gen_random_uuid();
  v_grupo_expirado uuid  := pg_catalog.gen_random_uuid();
  v_grupo_timeout_remocao uuid  := pg_catalog.gen_random_uuid();

  v_matricula_futura uuid  := pg_catalog.gen_random_uuid();
  v_matricula_iniciada uuid  := pg_catalog.gen_random_uuid();
  v_matricula_expirada uuid  := pg_catalog.gen_random_uuid();
  v_matricula_remocao uuid  := pg_catalog.gen_random_uuid();
  v_matricula_timeout uuid  := pg_catalog.gen_random_uuid();

  v_pagamento_futuro uuid  := pg_catalog.gen_random_uuid();
  v_pagamento_iniciado uuid  := pg_catalog.gen_random_uuid();
  v_pagamento_renovacao uuid;
  v_pagamento_renovacao_repetido uuid;
  v_pagamento_expirado uuid  := pg_catalog.gen_random_uuid();
  v_pagamento_remocao uuid  := pg_catalog.gen_random_uuid();
  v_pagamento_timeout uuid  := pg_catalog.gen_random_uuid();

  v_periodo_base uuid  := pg_catalog.gen_random_uuid();
  v_periodo_reinsercao uuid  := pg_catalog.gen_random_uuid();
  v_periodo_expirado uuid  := pg_catalog.gen_random_uuid();

  v_worker uuid  := pg_catalog.gen_random_uuid();
  v_worker_novo uuid := pg_catalog.gen_random_uuid();
  v_lease uuid;
  v_claim record;
  v_confirmacao record;
  v_operacao_id uuid;
  v_periodo_id uuid;
  v_inicio timestamptz;
  v_termino timestamptz;
  v_status text;
  v_raised boolean;
  v_count integer;
begin
  -- IDs determinísticos tornam a execução repetível; rollback limpa tudo.
  insert into public.alunos(id, nome, telefone)
  values (v_aluno, 'TESTE REGRESSAO CONCESSOES', '81999990000');

  insert into public.cursos(id, nome, formato)
  values (v_curso, 'CURSO TESTE REGRESSAO', 'turma');

  insert into public.turmas(
    id, curso_id, nome, data_inicio, data_fim, status, inicio_em, fuso_horario
  ) values
    (v_turma_futura, v_curso, 'Turma futura teste',
      current_date + 2, current_date + 32, 'planejada',
      pg_catalog.now() + interval '2 days', 'America/Recife'),
    (v_turma_iniciada, v_curso, 'Turma iniciada teste',
      current_date - 1, current_date + 29, 'ativa',
      pg_catalog.now() - interval '1 day', 'America/Recife'),
    (v_turma_renovacao, v_curso, 'Turma renovacao teste',
      current_date - 30, current_date + 30, 'ativa',
      pg_catalog.now() - interval '30 days', 'America/Recife'),
    (v_turma_expirada, v_curso, 'Turma expirada teste',
      current_date - 60, current_date - 30, 'concluida',
      pg_catalog.now() - interval '60 days', 'America/Recife'),
    (v_turma_remocao, v_curso, 'Turma remocao teste',
      current_date - 10, current_date + 20, 'ativa',
      pg_catalog.now() - interval '10 days', 'America/Recife'),
    (v_turma_timeout, v_curso, 'Turma timeout teste',
      current_date - 10, current_date + 20, 'ativa',
      pg_catalog.now() - interval '10 days', 'America/Recife');

  insert into public.produtos(id, curso_id, turma_id, nome, tipo, preco, duracao_dias)
  values
    (v_produto_futuro, v_curso, v_turma_futura, 'Primeira concessao futura', 'matricula_turma', 10, 30),
    (v_produto_iniciado, v_curso, v_turma_iniciada, 'Primeira concessao iniciada', 'matricula_turma', 10, 30),
    (v_produto_renovacao, null, null, 'Renovacao grupo especifico', 'periodo_acesso', 10, 15),
    (v_produto_expirado, v_curso, v_turma_expirada, 'Primeira concessao expirada', 'matricula_turma', 10, 30),
    (v_produto_remocao, v_curso, v_turma_remocao, 'Primeira concessao remocao', 'matricula_turma', 10, 30),
    (v_produto_timeout, v_curso, v_turma_timeout, 'Primeira concessao timeout', 'matricula_turma', 10, 30);

  insert into public.grupos_whatsapp(
    id, turma_id, nome, whatsapp_group_id, ativo, autorizado,
    disponivel_no_whatsapp, modo_operacao
  ) values
    (v_grupo_futuro, v_turma_futura, 'Grupo futuro teste', '120363000000000001@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_iniciado, v_turma_iniciada, 'Grupo iniciado teste', '120363000000000002@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_renovacao, v_turma_renovacao, 'Grupo renovacao teste', '120363000000000003@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_remocao, v_turma_remocao, 'Grupo remocao teste', '120363000000000004@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_timeout, v_turma_timeout, 'Grupo timeout teste', '120363000000000005@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_reinsercao, null, 'Grupo reinsercao teste', '120363000000000006@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_expirado, v_turma_expirada, 'Grupo expirado teste', '120363000000000007@g.us', true, true, true, 'operacao_controlada'),
    (v_grupo_timeout_remocao, null, 'Grupo timeout remocao teste', '120363000000000008@g.us', true, true, true, 'operacao_controlada');

  insert into public.turmas_grupos_whatsapp(turma_id, grupo_whatsapp_id, ativo)
  values
    (v_turma_futura, v_grupo_futuro, true),
    (v_turma_remocao, v_grupo_remocao, true),
    (v_turma_timeout, v_grupo_timeout, true),
    (v_turma_iniciada, v_grupo_iniciado, true),
    (v_turma_expirada, v_grupo_expirado, true);

  insert into public.matriculas(id, aluno_id, curso_id, turma_id, produto_id, status)
  values
    (v_matricula_futura, v_aluno, v_curso, v_turma_futura, v_produto_futuro, 'solicitada'),
    (v_matricula_iniciada, v_aluno, v_curso, v_turma_iniciada, v_produto_iniciado, 'solicitada'),
    (v_matricula_expirada, v_aluno, v_curso, v_turma_expirada, v_produto_expirado, 'solicitada'),
    (v_matricula_remocao, v_aluno, v_curso, v_turma_remocao, v_produto_remocao, 'solicitada'),
    (v_matricula_timeout, v_aluno, v_curso, v_turma_timeout, v_produto_timeout, 'solicitada');

  -- Cenários 1, 2 e fixtures de remoção/timeout: o Trigger só deve criar operações.
  insert into public.pagamentos(
    id, aluno_id, produto_id, matricula_id, valor, status, provedor, duracao_dias_contratada
  ) values (
    v_pagamento_futuro, v_aluno, v_produto_futuro, v_matricula_futura, 10, 'aprovado', 'manual', 30
  );

  insert into public.pagamentos(
    id, aluno_id, produto_id, matricula_id, valor, status, provedor, duracao_dias_contratada
  ) values (
    v_pagamento_iniciado, v_aluno, v_produto_iniciado, v_matricula_iniciada, 10, 'aprovado', 'manual', 30
  );

  insert into public.pagamentos(
    id, aluno_id, produto_id, matricula_id, valor, status, provedor, duracao_dias_contratada
  ) values
    (v_pagamento_expirado, v_aluno, v_produto_expirado, v_matricula_expirada, 10, 'aprovado', 'manual', 30),
    (v_pagamento_remocao, v_aluno, v_produto_remocao, v_matricula_remocao, 10, 'aprovado', 'manual', 30),
    (v_pagamento_timeout, v_aluno, v_produto_timeout, v_matricula_timeout, 10, 'aprovado', 'manual', 30);

  select count(*) into v_count
  from public.periodos_acesso
  where pagamento_id in (
    v_pagamento_futuro, v_pagamento_iniciado, v_pagamento_expirado,
    v_pagamento_remocao, v_pagamento_timeout
  );
  if v_count <> 0 then
    raise exception 'FALHA: Trigger criou periodo antes da confirmacao de presenca.';
  end if;

  -- 1. Primeira concessao futura: validade parte do inicio oficial da turma.
  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_worker, (
    select id from public.operacoes_grupo_whatsapp
    where pagamento_id = v_pagamento_futuro and grupo_id = v_grupo_futuro and acao = 'adicionar'
  ), 240);
  if v_claim.operacao_id is null then
    raise exception 'FALHA: primeira concessao futura nao foi reivindicada.';
  end if;
  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_claim.operacao_id, v_worker, v_claim.lease_token, null,
    '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
  );
  select inicio_em, termina_em, status into v_inicio, v_termino, v_status
  from public.periodos_acesso where id = v_confirmacao.periodo_acesso_id;
  if v_inicio <> (select inicio_em from public.turmas where id = v_turma_futura)
     or v_status <> 'agendado' then
    raise exception 'FALHA: primeira concessao futura nao iniciou no horario oficial ou nao ficou agendada.';
  end if;

  -- 2. Primeira concessao em turma ja iniciada: usa o inicio da turma, nao a compra.
  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_worker, (
    select id from public.operacoes_grupo_whatsapp
    where pagamento_id = v_pagamento_iniciado and grupo_id = v_grupo_iniciado and acao = 'adicionar'
  ), 240);
  if v_claim.operacao_id is null then
    raise exception 'FALHA: primeira concessao de turma iniciada nao foi reivindicada.';
  end if;
  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_claim.operacao_id, v_worker, v_claim.lease_token, null,
    '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
  );
  select inicio_em, termina_em, status into v_inicio, v_termino, v_status
  from public.periodos_acesso where id = v_confirmacao.periodo_acesso_id;
  if v_inicio <> (select inicio_em from public.turmas where id = v_turma_iniciada)
     or v_status <> 'ativo' then
    raise exception 'FALHA: primeira concessao de turma iniciada nao preservou inicio oficial/status ativo.';
  end if;

  -- Controle negativo: turma cuja validade ja terminou nao pode ser reivindicada.
  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_worker, (
    select id from public.operacoes_grupo_whatsapp
    where pagamento_id = v_pagamento_expirado and grupo_id = v_grupo_expirado and acao = 'adicionar'
  ), 240);
  if v_claim.operacao_id is not null then
    raise exception 'FALHA: worker reivindicou primeira concessao cuja validade ja expirou.';
  end if;

  -- 3. Renovacao: o produto delimita a turma; o novo periodo comeca no fim vigente.
  insert into public.periodos_acesso(
    id, aluno_id, grupo_id, inicio_em, termina_em, status
  ) values (
    v_periodo_base, v_aluno, v_grupo_renovacao,
    pg_catalog.now() - interval '30 days',
    pg_catalog.now() + interval '10 days',
    'ativo'
  );

  select * into v_claim
  from public.registrar_renovacao_acesso(
    v_aluno,
    v_grupo_renovacao,
    v_produto_renovacao,
    'manual',
    'TESTE-RENOVACAO-REGRESSAO',
    'aprovado'
  );

  v_pagamento_renovacao := v_claim.pagamento_id;

  if v_pagamento_renovacao is null
     or v_claim.periodo_acesso_id is not null
     or v_claim.inicio_em is not null
     or v_claim.termina_em is not null then
    raise exception 'FALHA: RPC de renovacao criou ou retornou periodo antes da confirmacao de presenca.';
  end if;

  select pagamento_id into v_pagamento_renovacao_repetido
  from public.registrar_renovacao_acesso(
    v_aluno,
    v_grupo_renovacao,
    v_produto_renovacao,
    'manual',
    'TESTE-RENOVACAO-REGRESSAO',
    'aprovado'
  );

  if v_pagamento_renovacao_repetido is distinct from v_pagamento_renovacao then
    raise exception 'FALHA: repeticao da RPC de renovacao criou outro pagamento.';
  end if;

  if not exists (
    select 1 from public.pagamentos
    where id = v_pagamento_renovacao and grupo_id = v_grupo_renovacao
  ) then
    raise exception 'FALHA: pagamento de renovacao nao preservou o grupo de destino.';
  end if;

  if exists (
    select 1 from public.periodos_acesso
    where pagamento_id = v_pagamento_renovacao
  ) then
    raise exception 'FALHA: RPC/Trigger criou periodo de renovacao antes da confirmacao de presenca.';
  end if;

  select count(*) into v_count
  from public.operacoes_grupo_whatsapp
  where pagamento_id = v_pagamento_renovacao and acao = 'adicionar';
  if v_count <> 1 or not exists (
    select 1 from public.operacoes_grupo_whatsapp
    where pagamento_id = v_pagamento_renovacao
      and grupo_id = v_grupo_renovacao
      and tipo_concessao = 'renovacao'
      and periodo_base_id = v_periodo_base
  ) then
    raise exception 'FALHA: renovacao nao foi limitada ao grupo/turma do produto ou perdeu o periodo-base.';
  end if;

  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_worker, (
    select id from public.operacoes_grupo_whatsapp
    where pagamento_id = v_pagamento_renovacao and grupo_id = v_grupo_renovacao and acao = 'adicionar'
  ), 240);
  if v_claim.operacao_id is null or v_claim.tipo_concessao <> 'renovacao'
     or v_claim.periodo_base_id <> v_periodo_base then
    raise exception 'FALHA: reivindicacao da renovacao nao retornou o periodo-base.';
  end if;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_claim.operacao_id, v_worker, v_claim.lease_token, null,
    '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
  );
  select inicio_em, termina_em into v_inicio, v_termino
  from public.periodos_acesso where id = v_confirmacao.periodo_acesso_id;
  if v_inicio <> (select termina_em from public.periodos_acesso where id = v_periodo_base)
     or v_termino <> (
       ((v_inicio at time zone 'America/Recife') + interval '15 days')
       at time zone 'America/Recife'
     ) then
    raise exception 'FALHA: renovacao nao comecou no termino do periodo vigente ou nao aplicou 15 dias locais.';
  end if;

  -- 4. Reinsercao valida: nao cria periodo novo nem altera a validade original.
  insert into public.periodos_acesso(
    id, aluno_id, grupo_id, inicio_em, termina_em, status
  ) values (
    v_periodo_reinsercao, v_aluno, v_grupo_reinsercao,
    pg_catalog.now() - interval '5 days',
    pg_catalog.now() + interval '20 days',
    'ativo'
  );
  select inicio_em, termina_em into v_inicio, v_termino
  from public.periodos_acesso where id = v_periodo_reinsercao;

  insert into public.participacoes_grupo(
    aluno_id, grupo_id, status, entrou_em, saiu_em
  ) values (
    v_aluno, v_grupo_reinsercao, 'removido',
    pg_catalog.now() - interval '6 days',
    pg_catalog.now() - interval '5 days'
  );

  select operacao_id into v_operacao_id
  from public.solicitar_reinsercao_grupo_whatsapp(
    v_aluno, v_grupo_reinsercao, v_periodo_reinsercao,
    'a0000000-0000-4000-8000-000000000001'
  );
  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(v_worker, v_operacao_id, 240);
  if v_claim.operacao_id is null or v_claim.tipo_concessao <> 'reinsercao'
     or v_claim.pagamento_id is not null or v_claim.matricula_id is not null then
    raise exception 'FALHA: reinsercao nao foi reivindicada de forma independente de pagamento/matricula.';
  end if;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_claim.operacao_id, v_worker, v_claim.lease_token, null,
    '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
  );
  if v_confirmacao.periodo_acesso_id <> v_periodo_reinsercao
     or not v_confirmacao.foi_reinsercao then
    raise exception 'FALHA: reinsercao nao reutilizou o periodo original.';
  end if;
  select count(*) into v_count
  from public.periodos_acesso
  where aluno_id = v_aluno and grupo_id = v_grupo_reinsercao;
  if v_count <> 1 then
    raise exception 'FALHA: reinsercao criou um novo periodo de acesso.';
  end if;
  if v_inicio <> (select inicio_em from public.periodos_acesso where id = v_periodo_reinsercao)
     or v_termino <> (select termina_em from public.periodos_acesso where id = v_periodo_reinsercao) then
    raise exception 'FALHA: reinsercao alterou a validade original.';
  end if;

  -- 5. Reinsercao vencida: deve ser rejeitada e nao criar operacao.
  insert into public.periodos_acesso(
    id, aluno_id, grupo_id, inicio_em, termina_em, status
  ) values (
    v_periodo_expirado, v_aluno, v_grupo_reinsercao,
    pg_catalog.now() - interval '60 days',
    pg_catalog.now() - interval '30 days',
    'vencido'
  );
  v_raised := false;
  begin
    perform public.solicitar_reinsercao_grupo_whatsapp(
      v_aluno, v_grupo_reinsercao, v_periodo_expirado,
      'a0000000-0000-4000-8000-000000000002'
    );
  exception when others then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FALHA: reinsercao com periodo vencido foi aceita.';
  end if;
  if exists (
    select 1 from public.operacoes_grupo_whatsapp
    where chave_idempotencia = 'a0000000-0000-4000-8000-000000000002'
  ) then
    raise exception 'FALHA: reinsercao vencida deixou operacao criada.';
  end if;

  -- 6. Remocao concorrente: concessao pendente bloqueia reivindicacao e confirmacao.
  update public.participacoes_grupo
  set status = 'remocao_pendente',
      entrou_em = pg_catalog.now() - interval '2 days',
      saiu_em = null
  where id = (
    select id from public.participacoes_grupo
    where aluno_id = v_aluno and grupo_id = v_grupo_remocao
    order by created_at desc, id desc
    limit 1
  );

  insert into public.operacoes_grupo_whatsapp(
    aluno_id, grupo_id, acao, status, tipo_concessao
  ) values (
    v_aluno, v_grupo_remocao, 'remover', 'processando', 'primeira_concessao'
  ) returning id into v_operacao_id;

  update public.operacoes_grupo_whatsapp
  set worker_id = v_worker,
      lease_token = 'b0000000-0000-4000-8000-000000000001',
      lease_expires_at = pg_catalog.now() + interval '2 minutes'
  where id = v_operacao_id;

  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(
    v_worker,
    (select id from public.operacoes_grupo_whatsapp
      where pagamento_id = v_pagamento_remocao and grupo_id = v_grupo_remocao and acao = 'adicionar'),
    240
  );
  if v_claim.operacao_id is not null then
    raise exception 'FALHA: inclusao iniciou enquanto havia remocao em processamento.';
  end if;

  v_raised := false;
  begin
    perform public.confirmar_remocao_grupo_whatsapp(
      v_operacao_id, v_worker, 'b0000000-0000-4000-8000-000000000001', null,
      '{"membro_ausente_confirmado":true,"consulta_conclusiva":true}'::jsonb
    );
  exception when others then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FALHA: remocao foi confirmada apesar de concessao pendente.';
  end if;
  if (select status from public.operacoes_grupo_whatsapp where id = v_operacao_id) <> 'processando' then
    raise exception 'FALHA: remocao concorrente mudou de estado apesar do bloqueio.';
  end if;

  -- 7. Lease expirado apos inicio da inclusao: indeterminada, reconciliacao
  -- conclusiva de ausencia, nova reivindicacao com token novo e rejeicao do worker antigo.
  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(
    v_worker,
    (select id from public.operacoes_grupo_whatsapp
      where pagamento_id = v_pagamento_timeout and grupo_id = v_grupo_timeout and acao = 'adicionar'),
    240
  );
  if v_claim.operacao_id is null then
    raise exception 'FALHA: operacao de lease expirado nao foi reivindicada.';
  end if;

  v_operacao_id := v_claim.operacao_id;
  v_lease := v_claim.lease_token;

  update public.operacoes_grupo_whatsapp
  set lease_expires_at = pg_catalog.now() - interval '1 second'
  where id = v_operacao_id and status = 'processando';

  select * into v_confirmacao
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(
    v_worker_novo, v_operacao_id, 240
  );
  if v_confirmacao.operacao_id is not null then
    raise exception 'FALHA: lease expirado apos chamada potencialmente externa foi reivindicado sem reconciliacao.';
  end if;

  if (select status from public.operacoes_grupo_whatsapp where id = v_operacao_id)
     is distinct from 'indeterminada' then
    raise exception 'FALHA: expiracao do lease nao marcou inclusao como indeterminada.';
  end if;

  select * into v_confirmacao
  from public.reconciliar_inclusao_grupo_whatsapp(
    v_operacao_id,
    false,
    '{"consulta_conclusiva":true,"membro_encontrado":false}'::jsonb,
    'Teste: consulta conclusiva confirmou ausencia apos lease expirado.'
  );
  if v_confirmacao.status_final is distinct from 'pendente' then
    raise exception 'FALHA: reconciliacao conclusiva de ausencia nao liberou retry seguro.';
  end if;

  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(
    v_worker_novo, v_operacao_id, 240
  );
  if v_claim.operacao_id is distinct from v_operacao_id
     or v_claim.lease_token is null
     or v_claim.lease_token = v_lease then
    raise exception 'FALHA: nova reivindicacao nao gerou lease distinto para a mesma operacao.';
  end if;

  v_raised := false;
  begin
    perform public.confirmar_inclusao_grupo_whatsapp(
      v_operacao_id, v_worker, v_lease, null,
      '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
    );
  exception when others then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FALHA: worker antigo confirmou inclusao com lease/token vencido.';
  end if;

  if (select lease_token from public.operacoes_grupo_whatsapp where id = v_operacao_id)
     is distinct from v_claim.lease_token then
    raise exception 'FALHA: tentativa do worker antigo alterou o lease do novo worker.';
  end if;

  select * into v_confirmacao
  from public.confirmar_inclusao_grupo_whatsapp(
    v_operacao_id, v_worker_novo, v_claim.lease_token, null,
    '{"consulta_conclusiva":true,"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}'::jsonb
  );
  if (select status from public.operacoes_grupo_whatsapp where id = v_operacao_id)
     is distinct from 'concluida' then
    raise exception 'FALHA: worker com lease novo nao conseguiu confirmar inclusao.';
  end if;

  select count(*) into v_count
  from public.periodos_acesso
  where pagamento_id = v_pagamento_timeout
    and aluno_id = v_aluno
    and grupo_id = v_grupo_timeout;

  if v_count <> 1 then
    raise exception 'FALHA: reconciliacao/retry duplicou o periodo de acesso.';
  end if;

  select * into v_claim
  from public.reivindicar_inclusao_especifica_grupo_whatsapp(
    v_worker, v_operacao_id, 240
  );
  if v_claim.operacao_id is not null then
    raise exception 'FALHA: inclusao concluida foi reivindicada novamente.';
  end if;

  -- O mesmo comportamento de timeout deve valer para o worker de remocao.
  insert into public.participacoes_grupo(
    aluno_id, grupo_id, status, entrou_em
  ) values (
    v_aluno, v_grupo_timeout_remocao, 'remocao_pendente',
    pg_catalog.now() - interval '2 days'
  );
  insert into public.operacoes_grupo_whatsapp(
    aluno_id, grupo_id, acao, status, tipo_concessao
  ) values (
    v_aluno, v_grupo_timeout_remocao, 'remover', 'pendente', 'primeira_concessao'
  ) returning id into v_operacao_id;

  select * into v_claim
  from public.reivindicar_remocao_especifica_grupo_whatsapp(v_worker, v_operacao_id, 180);
  if v_claim.operacao_id is null then
    raise exception 'FALHA: remocao de timeout nao foi reivindicada.';
  end if;

  perform public.finalizar_operacao_grupo_whatsapp(
    v_claim.operacao_id, v_worker, v_claim.lease_token,
    'indeterminada',
    'Teste: timeout depois de iniciar a chamada externa de remocao.',
    '{"exige_reconciliacao":true,"chamada_externa_iniciada":true}'::jsonb,
    300
  );

  select * into v_claim
  from public.reivindicar_remocao_especifica_grupo_whatsapp(v_worker, v_operacao_id, 180);
  if v_claim.operacao_id is not null then
    raise exception 'FALHA: remocao indeterminada foi reivindicada novamente sem reconciliacao.';
  end if;

  v_raised := false;
  begin
    perform public.reconciliar_remocao_grupo_whatsapp(
      v_operacao_id,
      true,
      '{"consulta_conclusiva":false}'::jsonb,
      'Teste de reconciliacao de remocao inconclusiva.'
    );
  exception when others then
    v_raised := true;
  end;
  if not v_raised then
    raise exception 'FALHA: reconciliacao de remocao aceitou consulta inconclusiva.';
  end if;
  if (select status from public.operacoes_grupo_whatsapp where id = v_operacao_id)
     is distinct from 'indeterminada' then
    raise exception 'FALHA: reconciliacao inconclusiva alterou remocao indeterminada.';
  end if;

  raise notice 'APROVADO: concessao futura/iniciada/expirada, renovacao, reinsercao valida/vencida, concorrencia de remocao e timeout de inclusao/remocao.';
end;
$tests$;

rollback;
