-- Executar apenas em banco descartavel com schema, migrations e fixture local carregados.
begin;

create temporary table chamadas_externas_mock (
  operacao_id uuid not null,
  worker_id uuid not null
) on commit drop;

savepoint antes_cenario_a;
do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  worker_a uuid := gen_random_uuid();
  worker_b uuid := gen_random_uuid();
  anterior record;
  nova record;
begin
  select * into strict anterior from public.reservar_criacao_grupo_whatsapp(turma, worker_a, 30);
  if anterior.status is distinct from 'reserva_adquirida'
     or anterior.lease_token is null
     or not exists (
       select 1 from public.operacoes_criacao_grupo_whatsapp
       where id = anterior.operacao_id and chamada_externa_iniciada_em is null
     ) then
    raise exception 'A: reserva inicial sem chamada externa esperada';
  end if;

  update public.operacoes_criacao_grupo_whatsapp
  set lease_expires_at = now() - interval '1 second' where id = anterior.operacao_id;

  select * into strict nova from public.reservar_criacao_grupo_whatsapp(turma, worker_b, 30);
  if nova.status is distinct from 'reserva_adquirida'
     or nova.operacao_id is not distinct from anterior.operacao_id
     or nova.lease_token is null or nova.lease_token = anterior.lease_token
     or not exists (
       select 1 from public.operacoes_criacao_grupo_whatsapp
       where id = anterior.operacao_id and status = 'falha'
         and chamada_externa_iniciada_em is null
         and worker_id is null and lease_token is null and lease_expires_at is null
     ) then
    raise exception 'A: esperada nova reserva e liberacao da anterior';
  end if;

  if public.marcar_inicio_criacao_grupo_whatsapp(anterior.operacao_id, worker_a, anterior.lease_token) then
    insert into chamadas_externas_mock values (anterior.operacao_id, worker_a);
  end if;
  if public.marcar_inicio_criacao_grupo_whatsapp(nova.operacao_id, worker_b, nova.lease_token) then
    insert into chamadas_externas_mock values (nova.operacao_id, worker_b);
  end if;
  if (select count(*) from chamadas_externas_mock) <> 1
     or not exists (select 1 from chamadas_externas_mock where operacao_id = nova.operacao_id and worker_id = worker_b) then
    raise exception 'A: somente o novo dono pode iniciar a chamada simulada';
  end if;
  raise notice 'A aprovado: novo token; reserva antiga em falha; uma chamada simulada';
end $$;
rollback to savepoint antes_cenario_a;

do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  worker_a uuid := gen_random_uuid();
  worker_b uuid := gen_random_uuid();
  anterior record;
  tentativa record;
  status_reconciliado text;
begin
  select * into strict anterior from public.reservar_criacao_grupo_whatsapp(turma, worker_a, 30);
  if anterior.status is distinct from 'reserva_adquirida' or anterior.lease_token is null then
    raise exception 'B: reserva inicial esperada';
  end if;
  if not public.marcar_inicio_criacao_grupo_whatsapp(anterior.operacao_id, worker_a, anterior.lease_token) then
    raise exception 'B: marcador externo nao persistido';
  end if;
  insert into chamadas_externas_mock values (anterior.operacao_id, worker_a);
  update public.operacoes_criacao_grupo_whatsapp
  set lease_expires_at = now() - interval '1 second' where id = anterior.operacao_id;

  select * into strict tentativa from public.reservar_criacao_grupo_whatsapp(turma, worker_b, 30);
  if tentativa.status is distinct from 'indeterminada'
     or tentativa.operacao_id is distinct from anterior.operacao_id
     or tentativa.lease_token is not null or tentativa.lease_expires_at is not null
     or not exists (
       select 1 from public.operacoes_criacao_grupo_whatsapp
       where id = anterior.operacao_id and status = 'indeterminada'
         and chamada_externa_iniciada_em is not null
         and worker_id is null and lease_token is null and lease_expires_at is null
     ) then
    raise exception 'B: esperada operacao indeterminada com marcador preservado e sem lease';
  end if;

  select * into strict tentativa from public.reservar_criacao_grupo_whatsapp(turma, worker_b, 30);
  if tentativa.status is distinct from 'indeterminada'
     or tentativa.operacao_id is distinct from anterior.operacao_id
     or tentativa.lease_token is not null
     or public.marcar_inicio_criacao_grupo_whatsapp(anterior.operacao_id, worker_a, anterior.lease_token)
     or (select count(*) from chamadas_externas_mock) <> 1 then
    raise exception 'B: nova tentativa automatica ou token antigo aceito';
  end if;

  begin
    perform public.reconciliar_criacao_grupo_whatsapp(
      anterior.operacao_id, false, null, '{"consulta_conclusiva":false,"grupo_encontrado":false}'
    );
    raise exception 'B: reconciliacao inconclusiva deveria ser rejeitada';
  exception when raise_exception then
    if sqlerrm not like 'A reconciliacao exige consulta conclusiva%' then raise; end if;
  end;

  status_reconciliado := public.reconciliar_criacao_grupo_whatsapp(
    anterior.operacao_id, false, null, '{"consulta_conclusiva":true,"grupo_encontrado":false}'
  );
  select * into strict tentativa from public.reservar_criacao_grupo_whatsapp(turma, worker_b, 30);
  if status_reconciliado is distinct from 'falha_reconciliada_sem_grupo'
     or tentativa.status is distinct from 'reserva_adquirida'
     or tentativa.operacao_id is not distinct from anterior.operacao_id
     or tentativa.lease_token is null
     or (select count(*) from chamadas_externas_mock) <> 1 then
    raise exception 'B: somente a reconciliacao conclusiva pode liberar nova reserva';
  end if;
  raise notice 'B aprovado: nenhuma chamada repetida; nova reserva apenas apos reconciliacao conclusiva';
end $$;

savepoint antes_filtro_inclusao;
do $$
declare
  grupo constant uuid := '77777777-7777-4777-8777-777777777701';
  worker_a uuid := gen_random_uuid();
  worker_b uuid := gen_random_uuid();
  alvo uuid;
  outra uuid;
  reserva record;
  token uuid;
begin
  insert into public.turmas_grupos_whatsapp (turma_id, grupo_whatsapp_id, ativo)
  values ('33333333-3333-4333-8333-333333333301', grupo, true);

  insert into public.operacoes_grupo_whatsapp (grupo_id, aluno_id, pagamento_id, matricula_id)
  values (grupo, '11111111-1111-4111-8111-111111111101',
    '66666666-6666-4666-8666-666666666601', '55555555-5555-4555-8555-555555555501')
  on conflict (pagamento_id, grupo_id, acao) do update set agendada_para = now()
  returning id into alvo;

  insert into public.operacoes_grupo_whatsapp (grupo_id, aluno_id, pagamento_id, matricula_id)
  values (grupo, '11111111-1111-4111-8111-111111111102',
    '66666666-6666-4666-8666-666666666602', '55555555-5555-4555-8555-555555555502')
  on conflict (pagamento_id, grupo_id, acao) do update set agendada_para = now()
  returning id into outra;

  begin
    perform public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_a, gen_random_uuid(), 240);
    raise exception 'UUID inexistente deveria falhar';
  exception when raise_exception then
    if sqlerrm not like '%inclus%o n%o encontrada%' then raise; end if;
  end;

  update public.operacoes_grupo_whatsapp
  set status = 'indeterminada' where id = alvo;
  if exists (select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_a, alvo, 240)) then
    raise exception 'Alvo indeterminado nao pode ser reivindicado';
  end if;

  -- Fixture local: restaura o alvo para provar a selecao entre dois itens elegiveis.
  update public.operacoes_grupo_whatsapp set status = 'pendente' where id = alvo;
  select * into strict reserva from public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_a, alvo, 240);
  token := reserva.lease_token;
  if reserva.operacao_id is distinct from alvo or token is null or reserva.lease_expires_at <= now() then
    raise exception 'Reserva nao corresponde ao alvo ou lease invalido';
  end if;

  if exists (select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_b, alvo, 240))
     or not exists (
       select 1 from public.operacoes_grupo_whatsapp
       where id = alvo and status = 'processando' and worker_id = worker_a and lease_token = token
     )
     or not exists (
       select 1 from public.operacoes_grupo_whatsapp
       where id = outra and status = 'pendente' and worker_id is null and lease_token is null and tentativas = 0
     ) then
    raise exception 'Outro dono obteve o lease ou o item nao solicitado foi alterado';
  end if;

  -- Demonstra que o outro item permaneceu elegivel e tinha de ser pedido pelo proprio UUID.
  select * into strict reserva from public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_b, outra, 240);
  if reserva.operacao_id is distinct from outra or reserva.lease_token is null then
    raise exception 'O outro item deveria ser elegivel com seu proprio UUID';
  end if;
  raise notice 'Inclusao aprovada: filtro exclusivo entre dois itens elegiveis e lease ativo preservado';
end $$;
rollback to savepoint antes_filtro_inclusao;

-- Inclusao conserva a regra conservadora; remocao distingue inicio externo persistido.
-- A inclusao indeterminada impede nova reivindicacao da remocao antes da chamada.
do $$
declare
  aluno constant uuid := '11111111-1111-4111-8111-111111111102';
  grupo constant uuid := '77777777-7777-4777-8777-777777777701';
  pagamento constant uuid := '66666666-6666-4666-8666-666666666602';
  matricula constant uuid := '55555555-5555-4555-8555-555555555502';
  worker_a uuid := gen_random_uuid();
  worker_b uuid := gen_random_uuid();
  inclusao uuid;
  remocao uuid;
begin
  insert into public.operacoes_grupo_whatsapp (
    aluno_id, grupo_id, pagamento_id, matricula_id, acao, status, worker_id, lease_token, lease_expires_at
  ) values (
    aluno, grupo, pagamento, matricula, 'adicionar', 'processando', worker_a, gen_random_uuid(), now() - interval '1 second'
  )
  on conflict (pagamento_id, grupo_id, acao) do update
  set status = excluded.status, worker_id = excluded.worker_id,
      lease_token = excluded.lease_token, lease_expires_at = excluded.lease_expires_at
  returning id into inclusao;

  insert into public.operacoes_grupo_whatsapp (
    aluno_id, grupo_id, acao, status, worker_id, lease_token, lease_expires_at
  ) values (
    aluno, grupo, 'remover', 'processando', worker_a, gen_random_uuid(), now() - interval '1 second'
  ) returning id into remocao;

  if exists (select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(worker_b, inclusao, 30))
     or exists (select 1 from public.reivindicar_remocao_especifica_grupo_whatsapp(worker_b, remocao, 30)) then
    raise exception 'Inclusao/remocao: lease vencido nao pode ser reivindicado';
  end if;

  if not exists (
    select 1 from public.operacoes_grupo_whatsapp
    where id = remocao and status = 'pendente'
      and chamada_externa_iniciada_em is null
      and worker_id is null and lease_token is null and lease_expires_at is null
  ) then
    raise exception 'Remocao antes da chamada: esperada pendencia sem lease';
  end if;

  -- Fixture de uma remocao que ja iniciou a chamada antes da expiracao.
  update public.operacoes_grupo_whatsapp
  set status = 'processando', worker_id = worker_a,
      lease_token = gen_random_uuid(), lease_expires_at = now() - interval '1 second',
      chamada_externa_iniciada_em = now() - interval '2 seconds'
  where id = remocao;

  -- A transicao pendente -> processando inicializa e limpa as fases novas.
  -- A fixture precisa representar o marcador do protocolo vigente, nao
  -- somente a coluna legada; simula estado persistido antes da expiracao.
  update public.operacoes_grupo_whatsapp
  set mutacao_autorizada_em = now() - interval '3 seconds',
      mutacao_inicio_em = now() - interval '2 seconds',
      mutacao_titular = worker_a,
      mutacao_credencial_hash = encode(sha256(convert_to(lease_token::text,'UTF8')),'hex')
  where id = remocao;

  if not exists (select 1 from public.operacoes_grupo_whatsapp
    where id=remocao and mutacao_protocolo and mutacao_inicio_em is not null
      and mutacao_autorizada_em <= mutacao_inicio_em and mutacao_revogada_em is null) then
    raise exception 'Fixture de remocao nao representa inicio do protocolo vigente';
  end if;

  if exists (select 1 from public.reivindicar_remocao_especifica_grupo_whatsapp(worker_b, remocao, 30)) then
    raise exception 'Remocao apos inicio externo nao pode ser reivindicada';
  end if;

  if (select count(*) from public.operacoes_grupo_whatsapp
      where id in (inclusao, remocao) and status = 'indeterminada'
        and worker_id is null and lease_token is null and lease_expires_at is null) <> 2 then
    raise exception 'Inclusao/remocao: esperadas duas operacoes indeterminadas sem lease; estados: %',
      (select jsonb_agg(jsonb_build_object('acao',acao,'status',status,
        'tem_worker',worker_id is not null,'tem_token',lease_token is not null,
        'tem_vencimento',lease_expires_at is not null,
        'inicio_externo',chamada_externa_iniciada_em is not null,
        'protocolo',mutacao_protocolo,'inicio_mutacao',mutacao_inicio_em is not null) order by acao)
       from public.operacoes_grupo_whatsapp where id in (inclusao,remocao));
  end if;
  raise notice 'Inclusao/remocao aprovadas: expiram em indeterminada sem nova reivindicacao';
end $$;

rollback;
