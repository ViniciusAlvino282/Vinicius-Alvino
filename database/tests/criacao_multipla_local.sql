begin;
do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  curso constant uuid := '22222222-2222-4222-8222-222222222201';
  produto constant uuid := '44444444-4444-4444-8444-444444444401';
  aid uuid;
  mid uuid;
  telefone text;
begin
  for i in 1..9 loop
    aid := pg_catalog.gen_random_uuid();
    mid := pg_catalog.gen_random_uuid();
    telefone := case i
      when 1 then '+491760000000'
      when 7 then '+491760000001'
      else '+5581700000' || lpad(i::text, 2, '0') end;
    insert into public.alunos(id,nome,telefone) values(aid,'Participante sintetico ' || i,telefone);
    insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
    values(mid,aid,curso,turma,produto,'solicitada');
    insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
    values(aid,produto,mid,10,case when i=8 then 'pendente' else 'aprovado' end,'manual',30,
      now() - make_interval(days => 10-i));
    if i=9 then update public.matriculas set status='suspensa' where id=mid; end if;
  end loop;
end $$;

savepoint antes_leases_multiplos;
do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  w uuid := pg_catalog.gen_random_uuid();
  antes jsonb;
  nova jsonb;
  op uuid;
begin
  antes := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  op := (antes->>'operacao_id')::uuid;
  update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=now()-interval '1 second' where id=op;
  nova := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  if nova->>'status' <> 'reserva_adquirida' or nova->>'operacao_id' = op::text
    or nova->'participantes' is distinct from antes->'participantes' then
    raise exception 'Lease multiplo expirado antes do inicio deveria permitir nova reserva';
  end if;
  op := (nova->>'operacao_id')::uuid;
  if not public.marcar_inicio_criacao_grupo_whatsapp(op,w,(nova->>'lease_token')::uuid) then
    raise exception 'Marcador multiplo deveria ser registrado';
  end if;
  update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=now()-interval '1 second' where id=op;
  nova := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  if nova->>'status' <> 'indeterminada' or nova->>'operacao_id' <> op::text then
    raise exception 'Lease multiplo expirado apos inicio nao pode ser retomado automaticamente';
  end if;
end $$;
rollback to savepoint antes_leases_multiplos;

-- Cada cenario usa a mesma fixture e reverte suas proprias gravacoes.
do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  jid constant text := '120363000000005556@g.us';
  cenario record;
  w uuid;
  r jsonb;
  op uuid;
  token uuid;
  grupo uuid;
  evidencias jsonb;
  esperado text;
begin
  for cenario in select * from (values
    ('primeiro_ausente', array[2,3,4,5], null::integer, 'admin', 4),
    ('somente_ultimo', array[5], null, 'admin', 1),
    ('todos_presentes', array[1,2,3,4,5], null, 'superadmin', 5),
    ('todos_ausentes', array[]::integer[], null, 'admin', 0),
    ('inconclusivo', array[1,2,3,4], 5, 'admin', 0),
    ('bot_sem_admin', array[1,2,3,4,5], null, 'member', 0)
  ) casos(nome, ordens_presentes, ordem_inconclusiva, papel, periodos)
  loop
    begin
      w := pg_catalog.gen_random_uuid();
      r := public.reservar_criacao_grupo_whatsapp_multipla(turma, w, 240, 5);
      op := (r->>'operacao_id')::uuid;
      token := (r->>'lease_token')::uuid;
      if public.marcar_inicio_criacao_grupo_whatsapp(op,w,token) is distinct from true
        or public.registrar_grupo_criado_whatsapp(op,w,token,jid) is distinct from true then
        raise exception 'Falha na preparacao do cenario %', cenario.nome;
      end if;

      select jsonb_build_object(
        'grupo_jid', jid, 'addressing_mode', 'pn',
        'bot', jsonb_build_object('jid','5581999999999@s.whatsapp.net','papel',cenario.papel),
        'participantes', jsonb_agg(jsonb_build_object(
          'aluno_id', p.aluno_id, 'identificador', p.jid_planejado, 'lista_comparavel', true,
          'status', case when p.ordem = cenario.ordem_inconclusiva then 'inconclusivo'
            when p.ordem = any(cenario.ordens_presentes) then 'presente' else 'ausente' end
        ) order by p.ordem)
      ) into evidencias
      from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id = op;

      esperado := case when cenario.periodos > 0 then 'confirmado' else 'indeterminada' end;
      if public.confirmar_criacao_grupo_whatsapp_multipla(op,w,token,evidencias) is distinct from esperado then
        raise exception 'Resultado inesperado no cenario %', cenario.nome;
      end if;
      if public.confirmar_criacao_grupo_whatsapp_multipla(op,w,token,evidencias) is distinct from esperado then
        raise exception 'Reenvio nao idempotente no cenario %', cenario.nome;
      end if;

      select o.grupo_whatsapp_id into strict grupo from public.operacoes_criacao_grupo_whatsapp o
      where o.id = op and o.whatsapp_group_jid = jid
        and o.status = case when esperado = 'confirmado' then 'concluida' else 'indeterminada' end;
      if (grupo is null) is distinct from (cenario.periodos = 0)
        or (select count(*) from public.periodos_acesso pa where pa.grupo_id = grupo) <> cenario.periodos
        or (esperado = 'indeterminada' and exists (
          select 1 from public.turmas_grupos_whatsapp tg where tg.turma_id = turma and tg.ativo
        )) then
        raise exception 'Grupo ou concessoes indevidos no cenario %', cenario.nome;
      end if;
      if esperado = 'confirmado' and exists (
        select 1 from public.participantes_criacao_grupo_whatsapp p
        where p.operacao_criacao_id = op and p.status = 'ausente' and (
          exists (select 1 from public.periodos_acesso pa where pa.grupo_id = grupo and pa.aluno_id = p.aluno_id)
          or not exists (select 1 from public.operacoes_grupo_whatsapp o
            where o.grupo_id = grupo and o.aluno_id = p.aluno_id and o.acao = 'adicionar' and o.status = 'pendente')
        )
      ) then
        raise exception 'Aluno ausente recebeu acesso ou perdeu inclusao pendente no cenario %', cenario.nome;
      end if;

      raise sqlstate 'P9001';
    exception when sqlstate 'P9001' then
      null;
    end;
  end loop;
end $$;

do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  w uuid := pg_catalog.gen_random_uuid();
  r jsonb;
  concorrente jsonb;
  concorrente_individual record;
  op uuid;
  token uuid;
  inicio boolean;
  evidencias jsonb;
  status_final text;
begin
  r := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  op := (r->>'operacao_id')::uuid;
  token := (r->>'lease_token')::uuid;
  if r->>'status' <> 'reserva_adquirida' or token is null or jsonb_array_length(r->'participantes') <> 5
     or r->'participantes'->0->>'jid' <> '491760000000@s.whatsapp.net' then
    raise exception 'Reserva deveria selecionar cinco PNs e preservar o DDI internacional';
  end if;
  if (select count(distinct jid_planejado) from public.participantes_criacao_grupo_whatsapp where operacao_criacao_id=op) <> 5
    or exists (select 1 from public.participantes_criacao_grupo_whatsapp p
      join public.alunos a on a.id=p.aluno_id where p.operacao_criacao_id=op and a.nome in
      ('Participante sintetico 8','Participante sintetico 9')) then
    raise exception 'Reserva contem duplicata ou inelegivel';
  end if;
  concorrente := public.reservar_criacao_grupo_whatsapp_multipla(turma,pg_catalog.gen_random_uuid(),240,5);
  if concorrente->>'status' is distinct from 'processando'
     or concorrente->>'operacao_id' is distinct from op::text
     or concorrente->>'lease_token' is not null or concorrente ? 'worker_id' then
    raise exception 'Segunda reserva multipla deve retornar estado sem credencial do titular';
  end if;

  select * into strict concorrente_individual
  from public.reservar_criacao_grupo_whatsapp(turma, pg_catalog.gen_random_uuid(), 240);
  if concorrente_individual.status is distinct from 'processando'
     or concorrente_individual.operacao_id is distinct from op
     or concorrente_individual.lease_token is not null then
    raise exception 'Reserva individual nao adquirida deve ocultar o token do titular';
  end if;

  begin
    update public.alunos set telefone='+491760999999'
    where id=(r->'participantes'->0->>'aluno_id')::uuid;
    perform public.marcar_inicio_criacao_grupo_whatsapp(op,w,token);
    raise exception 'Mudanca de PN deveria bloquear o inicio';
  exception when raise_exception then
    if sqlerrm not like 'Um participante reservado%' then raise; end if;
  end;

  inicio := public.marcar_inicio_criacao_grupo_whatsapp(op,w,token);
  if inicio is not true or public.marcar_inicio_criacao_grupo_whatsapp(op,w,token) is true then
    raise exception 'Esperada autorizacao unica da chamada';
  end if;
  if not public.registrar_grupo_criado_whatsapp(op,w,token,'120363000000005555@g.us') then
    raise exception 'Grupo simulado nao registrado';
  end if;

  select jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'identificador',p.jid_planejado,
    'lista_comparavel',true,'status',case ordem
    when 1 then 'ausente' when 2 then 'inconclusivo' else 'presente' end))
  into evidencias from public.participantes_criacao_grupo_whatsapp p where operacao_criacao_id=op;
  evidencias := jsonb_build_object('grupo_jid','120363000000005555@g.us','participantes',evidencias,
    'addressing_mode','pn','bot',jsonb_build_object('jid','5581999999999@s.whatsapp.net','papel','admin'));
  status_final := public.confirmar_criacao_grupo_whatsapp_multipla(op,w,token,evidencias);
  if public.confirmar_criacao_grupo_whatsapp_multipla(op,w,token,evidencias) is distinct from status_final then
    raise exception 'Reenvio da evidencia apos perda da resposta deve devolver o resultado persistido';
  end if;
  if status_final <> 'indeterminada'
    or exists (select 1 from public.turmas_grupos_whatsapp where turma_id=turma and ativo)
    or not exists (select 1 from public.operacoes_criacao_grupo_whatsapp where id=op
      and status='indeterminada' and whatsapp_group_jid='120363000000005555@g.us') then
    raise exception 'Evidencia inconclusiva precisa manter o JID e bloquear publicacao do grupo';
  end if;

  concorrente := public.reservar_criacao_grupo_whatsapp_multipla(turma,pg_catalog.gen_random_uuid(),240,5);
  if concorrente->>'status' <> 'indeterminada' then raise exception 'Criacao indeterminada foi repetida'; end if;

  select jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'identificador',p.jid_planejado,
    'lista_comparavel',true,'status',case ordem
    when 1 then 'ausente' else 'presente' end))
  into evidencias from public.participantes_criacao_grupo_whatsapp p where operacao_criacao_id=op;
  evidencias := jsonb_build_object('grupo_jid','120363000000005555@g.us','participantes',evidencias,
    'consulta_conclusiva',true,'grupo_encontrado',true,
    'addressing_mode','pn','bot',jsonb_build_object('jid','5581999999999@s.whatsapp.net','papel','admin'));
  begin
    perform public.reconciliar_criacao_grupo_whatsapp_multipla(op,
      evidencias || '{"grupo_jid":"120363000000005556@g.us"}'::jsonb);
    raise exception 'JID divergente foi aceito';
  exception when raise_exception then
    if sqlerrm not like 'Operacao multipla indeterminada%' then raise; end if;
  end;
  if public.reconciliar_criacao_grupo_whatsapp_multipla(op,evidencias) <> 'confirmado' then
    raise exception 'Reconciliacao conclusiva deveria aceitar presenca parcial';
  end if;
  if (select count(*) from public.participantes_criacao_grupo_whatsapp p
    join public.operacoes_criacao_grupo_whatsapp c on c.id=p.operacao_criacao_id
    join public.operacoes_grupo_whatsapp o on o.grupo_id=c.grupo_whatsapp_id and o.aluno_id=p.aluno_id
    join public.periodos_acesso pa on pa.grupo_id=o.grupo_id and pa.aluno_id=o.aluno_id
    where c.id=op and p.status='presente' and o.status='concluida') <> 4
    or not exists (select 1 from public.participantes_criacao_grupo_whatsapp p
      join public.operacoes_criacao_grupo_whatsapp c on c.id=p.operacao_criacao_id
      join public.operacoes_grupo_whatsapp o on o.grupo_id=c.grupo_whatsapp_id and o.aluno_id=p.aluno_id
      where c.id=op and p.status='ausente' and o.status='pendente') then
    raise exception 'Presentes devem ter concessao confirmada e ausente deve aguardar inclusao';
  end if;
  if exists (
    select 1 from public.periodos_acesso pa
    join public.operacoes_criacao_grupo_whatsapp c on c.grupo_whatsapp_id = pa.grupo_id
    join public.turmas t on t.id = c.turma_id
    where c.id = op and pa.inicio_em is distinct from t.inicio_em
  ) then raise exception 'Inicio oficial da turma deve ser preservado'; end if;

  concorrente := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  if concorrente->>'status' <> 'grupo_existente' then raise exception 'Grupo ativo deveria impedir nova criacao'; end if;
end $$;
rollback;
