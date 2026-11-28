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


do $$
declare
  turma uuid := '33333333-3333-4333-8333-333333333301';
  w uuid := gen_random_uuid();
  r jsonb;
  op uuid;
  token uuid;
  ref text := '7K4M9X2P8D6R3N5T';
  nome text := 'Curso simulado [MG-7K4M9X2P8D6R3N5T]';
  conta text := '491760000000@s.whatsapp.net';
  jid text := '120363000000008888@g.us';
  journal jsonb;
  periodos bigint := (select count(*) from public.periodos_acesso);
begin
  r := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  op := (r->>'operacao_id')::uuid;
  token := (r->>'lease_token')::uuid;
  for i in 1..2 loop
    if public.preparar_correlacao_criacao_whatsapp(op,w,token,ref,nome,conta,'SIMULACAO') <> 'preparado'
      then raise exception 'Preparacao ou reenvio invalido'; end if;
  end loop;
  if not public.marcar_inicio_criacao_grupo_whatsapp(op,w,token) then raise exception 'Marcador rejeitado'; end if;
  update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=now()-interval '1 second' where id=op;
  r := public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
  if r->>'status' <> 'indeterminada' then raise exception 'Nova criacao liberada'; end if;

  begin
    perform public.reconciliar_criacao_grupo_whatsapp_multipla(op,
      jsonb_build_object('grupo_jid',jid,'consulta_conclusiva',true,'grupo_encontrado',true));
    raise exception 'Reconciliacao antiga aceitou JID ausente';
  exception when raise_exception then
    if sqlerrm not like 'Operacao multipla indeterminada%' then raise; end if;
  end;
  raise notice 'ANTES: reconciliacao exige JID persistido';

  journal := jsonb_build_object('versao',1,'ambiente','SIMULACAO','operacaoId',op,
    'turmaId',turma,'referencia',ref,'conta',conta,'nome',nome,'jid',jid,'recebidoEm',clock_timestamp());

  if public.recuperar_jid_criacao_whatsapp(op,w,'SIMULACAO',null,
      '{"candidatos":[{"referencia_confere":true}]}'::jsonb) <> 'sem_evidencia_determinante'
    or public.recuperar_jid_criacao_whatsapp(op,w,'SIMULACAO',journal || '{"conta":"outro"}','{}') <> 'journal_divergente'
    or public.recuperar_jid_criacao_whatsapp(op,w,'INTEGRACAO',journal,'{}') <> 'ambiente_divergente' then
    raise exception 'Evidencia insuficiente aceita';
  end if;
  if public.recuperar_jid_criacao_whatsapp(op,w,'SIMULACAO',journal,'{}') <> 'jid_recuperado'
    or public.recuperar_jid_criacao_whatsapp(op,w,'SIMULACAO',journal,'{}') <> 'jid_ja_persistido'
    or public.recuperar_jid_criacao_whatsapp(op,w,'SIMULACAO',journal || '{"jid":"99@g.us"}','{}') <> 'jid_divergente' then
    raise exception 'Recuperacao nao idempotente';
  end if;
  if (select count(*) from public.investigacoes_criacao_whatsapp where operacao_id=op) <> 6
    or (select count(*) from public.periodos_acesso) <> periodos
    or not exists (select 1 from public.operacoes_criacao_grupo_whatsapp
      where id=op and status='indeterminada' and whatsapp_group_jid=jid and lease_token is null) then
    raise exception 'Auditoria, isolamento da concessao ou invalidacao do lease falhou';
  end if;
  raise notice 'DEPOIS: JIDs recuperados=1, investigacoes=6, operacoes indeterminadas=1, novos periodos=0';
end $$;
rollback;
