-- Requer fixtures_concorrencia_local.sql.
begin;
do $$
declare
  turma constant uuid := '33333333-3333-4333-8333-333333333301';
  aluno constant uuid := '11111111-1111-4111-8111-111111111101';
  matricula constant uuid := '55555555-5555-4555-8555-555555555501';
  pagamento constant uuid := '66666666-6666-4666-8666-666666666601';
  produto constant uuid := '44444444-4444-4444-8444-444444444401';
  w constant uuid := gen_random_uuid();
  reserva record;
  multipla jsonb;
  e record;
  outro uuid := gen_random_uuid();
  outra_matricula uuid := gen_random_uuid();
  c record;
begin
  update public.alunos set telefone='+49123456' where id=aluno;
  select * into strict e from public.elegiveis_criacao_grupo_multipla(turma);
  if e.aluno_id is distinct from aluno or e.jid <> '49123456@s.whatsapp.net' then raise exception 'PN internacional alterado'; end if;

  begin
    select * into strict reserva from public.reservar_criacao_grupo_whatsapp(turma,w,240);
    if reserva.status <> 'reserva_adquirida' then raise exception 'Individual divergiu do seletor'; end if;
    select * into strict c from public.validar_primeiro_aluno_criacao_grupo_whatsapp(reserva.operacao_id,w,reserva.lease_token);
    if c.jid is distinct from e.jid then raise exception 'Revalidacao mudou PN'; end if;
    update public.alunos set telefone='+49123457' where id=aluno;
    begin
      perform public.marcar_inicio_criacao_grupo_whatsapp(reserva.operacao_id,w,reserva.lease_token);
      raise exception 'Marcador aceitou troca de telefone';
    exception when raise_exception then
      if sqlerrm not like 'Primeiro aluno perdeu elegibilidade%' then raise; end if;
    end;
    update public.alunos set telefone='+49123456' where id=aluno;
    if public.marcar_inicio_criacao_grupo_whatsapp(reserva.operacao_id,w,reserva.lease_token) is distinct from true then
      raise exception 'Marcador nao retomou apos corrigir fixture';
    end if;
    if public.registrar_grupo_criado_whatsapp(reserva.operacao_id,w,reserva.lease_token,'120363720900001234@g.us') is distinct from true then
      raise exception 'Fixture de criacao nao registrou JID';
    end if;
    begin
      perform public.confirmar_criacao_grupo_whatsapp(reserva.operacao_id,w,reserva.lease_token,
        jsonb_build_object('consulta_conclusiva',true,'participante_inicial_confirmado',true,
          'grupo_jid','120363720900001234@g.us','aluno_id',aluno,'participante_jid_planejado',e.jid,'addressing_mode','pn'));
      raise exception 'Confirmacao aceitou bot sem evidencia';
    exception when raise_exception then
      if sqlerrm not like 'A confirmacao exige consulta conclusiva%' then raise; end if;
    end;
    raise sqlstate 'P9011';
  exception when sqlstate 'P9011' then null;
  end;

  begin
    multipla:=public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5);
    if multipla->>'status' is distinct from 'reserva_adquirida' or multipla->'participantes'->0->>'jid' is distinct from e.jid then
      raise exception 'Multipla divergiu do seletor';
    end if;
    raise sqlstate 'P9011';
  exception when sqlstate 'P9011' then null;
  end;

  for c in select * from (values
      ('matricula_suspensa',format('update public.matriculas set status=''suspensa'' where id=%L',matricula)),
      ('pagamento_pendente',format('update public.pagamentos set status=''pendente'' where id=%L',pagamento)),
      ('produto_incompativel',format('update public.pagamentos set produto_id=''44444444-4444-4444-8444-444444444402'' where id=%L',pagamento)),
      ('duracao_ausente',format('update public.pagamentos set duracao_dias_contratada=null where id=%L; update public.produtos set duracao_dias=null where id=%L',pagamento,produto)),
      ('periodo_vencido',format('update public.turmas set inicio_em=now()-interval ''40 days'' where id=%L',turma)),
      ('telefone_ambiguo',format('update public.alunos set telefone=''81999990101'' where id=%L',aluno))
    ) v(nome,comando)
  loop
    begin
      execute c.comando;
      if exists(select 1 from public.elegiveis_criacao_grupo_multipla(turma))
         or (select status from public.reservar_criacao_grupo_whatsapp(turma,w,240)) is distinct from 'aguardando_aluno'
         or public.reservar_criacao_grupo_whatsapp_multipla(turma,w,240,5)->>'status' is distinct from 'aguardando_aluno' then
        raise exception 'Criterio divergente no cenario %',c.nome;
      end if;
      raise notice 'OK: %',c.nome;
      raise sqlstate 'P9011';
    exception when sqlstate 'P9011' then null;
    end;
  end loop;

  insert into public.alunos(id,nome,telefone) values(outro,'Fixture PN duplicado','+49123456');
  insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
  select outra_matricula,outro,curso_id,turma_id,produto_id,'solicitada' from public.matriculas where id=matricula;
  insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada)
  values(outro,produto,outra_matricula,10,'aprovado','manual',30);
  if exists(select 1 from public.elegiveis_criacao_grupo_multipla(turma)) then raise exception 'PN compartilhado foi elegivel'; end if;
  raise notice 'OK: PN curto explicitamente internacional, PN duplicado, reservas, troca de PN e evidencia administrativa.';
end $$;

do $$
declare
  aluno constant uuid := '11111111-1111-4111-8111-111111111102';
  matricula constant uuid := '55555555-5555-4555-8555-555555555502';
  pagamento constant uuid := '66666666-6666-4666-8666-666666666602';
  grupo constant uuid := '77777777-7777-4777-8777-777777777701';
  w constant uuid := gen_random_uuid();
  op uuid;
  claim record;
  resultado record;
  preflight jsonb;
begin
  update public.pagamentos set duracao_dias_contratada=null where id=pagamento;
  insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,matricula_id,pagamento_id,acao,status,tipo_concessao)
  values(aluno,grupo,matricula,pagamento,'adicionar','pendente','primeira_concessao')
  returning id into op;
  update public.grupos_whatsapp set autorizado=false where id=grupo;
  if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240)) then
    raise exception 'Grupo nao autorizado permitiu reivindicacao';
  end if;
  update public.grupos_whatsapp set autorizado=true where id=grupo;
  select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240);
  if claim.duracao_dias is distinct from 30 then raise exception 'Fallback divergente na reivindicacao'; end if;
  update public.matriculas set status='suspensa' where id=matricula;
  preflight:=public.validar_primeira_concessao_antes_mutacao_whatsapp(op,w,claim.lease_token,'5581999990102@s.whatsapp.net');
  if preflight->>'motivo' is distinct from 'primeira_concessao_inelegivel' then raise exception 'Mudanca da matricula ignorada'; end if;
  begin
    perform public.confirmar_inclusao_grupo_whatsapp(op,w,claim.lease_token,null,
       '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}');
    raise exception 'Confirmacao permitiu concessao inelegivel';
  exception when raise_exception then
    if sqlerrm <> 'Primeira concessao inelegivel para confirmacao.' then raise; end if;
  end;
  update public.matriculas set status='ativa' where id=matricula;
  if public.validar_primeira_concessao_antes_mutacao_whatsapp(op,w,claim.lease_token,'5581999990102@s.whatsapp.net')->>'autorizada' is distinct from 'true' then
    raise exception 'Preflight rejeitou a elegibilidade restaurada';
  end if;
  select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(op,w,claim.lease_token,null,
    '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}');
  if resultado.inicio_em is distinct from claim.turma_inicio_em
     or (select count(*) from public.periodos_acesso where pagamento_id=pagamento and grupo_id=grupo)<>1 then
    raise exception 'Data oficial ou unicidade da concessao perdida';
  end if;
  raise notice 'OK: elegibilidade restaurada, fallback coerente, mudanca legitima e grupo sem autorizacao.';
end $$;
rollback;
