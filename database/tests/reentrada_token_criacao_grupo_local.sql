-- Teste local: uma unica autorizacao por operacao.
begin;

do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  worker_a uuid := gen_random_uuid();
  worker_b uuid := gen_random_uuid();
  reserva record;
  inicio_original timestamptz;
  inicio_posterior timestamptz;
begin
  select * into strict reserva
  from public.reservar_criacao_grupo_whatsapp(turma, worker_a, 30);

  if reserva.status is distinct from 'reserva_adquirida'
     or reserva.lease_token is null then
    raise exception 'P1: reserva inicial nao adquirida';
  end if;

  -- Primeira autorizacao.
  if public.marcar_inicio_criacao_grupo_whatsapp(
    reserva.operacao_id, worker_a, reserva.lease_token
  ) is distinct from true then
    raise exception 'P1: primeira autorizacao recusada';
  end if;

  select chamada_externa_iniciada_em into inicio_original
  from public.operacoes_criacao_grupo_whatsapp
  where id = reserva.operacao_id;

  if inicio_original is null then
    raise exception 'P1: marcador de inicio nao persistido';
  end if;

  -- Segunda autorizacao com o mesmo token.
  if public.marcar_inicio_criacao_grupo_whatsapp(
    reserva.operacao_id, worker_a, reserva.lease_token
  ) is distinct from false then
    raise exception 'P1: reentrada com mesmo token foi autorizada';
  end if;

  select chamada_externa_iniciada_em into inicio_posterior
  from public.operacoes_criacao_grupo_whatsapp
  where id = reserva.operacao_id;

  if inicio_posterior is distinct from inicio_original then
    raise exception 'P1: timestamp original foi alterado';
  end if;

  -- Outro worker nao pode reutilizar o token.
  if public.marcar_inicio_criacao_grupo_whatsapp(
    reserva.operacao_id, worker_b, reserva.lease_token
  ) is distinct from false then
    raise exception 'P1: worker diferente foi autorizado';
  end if;

  -- Lease expirado nao pode autorizar nova chamada.
  update public.operacoes_criacao_grupo_whatsapp
  set lease_expires_at = now() - interval '1 second'
  where id = reserva.operacao_id;

  if public.marcar_inicio_criacao_grupo_whatsapp(
    reserva.operacao_id, worker_a, reserva.lease_token
  ) is distinct from false then
    raise exception 'P1: lease expirado foi autorizado';
  end if;

  -- Operacao indeterminada nao pode iniciar novamente.
  update public.operacoes_criacao_grupo_whatsapp
  set status = 'indeterminada',
      worker_id = null,
      lease_token = null,
      lease_expires_at = null
  where id = reserva.operacao_id;

  if public.marcar_inicio_criacao_grupo_whatsapp(
    reserva.operacao_id, worker_a, reserva.lease_token
  ) is distinct from false then
    raise exception 'P1: operacao indeterminada foi autorizada';
  end if;

  raise notice 'P1 aprovado: primeira autorizacao unica; reentradas bloqueadas';
end $$;

rollback;
