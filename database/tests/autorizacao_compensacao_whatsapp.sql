-- Requer renovacoes_sobreposicao_fixture.sql. Usa apenas identidades sintéticas.
begin;

create function pg_temp.falhar_vinculo_compensacao() returns trigger language plpgsql as $$
begin
  if current_setting('magika.fixture_falha_compensacao',true) = 'sim'
     and new.compensacao_remocao_id is not null then
    raise sqlstate 'P9012';
  end if;
  return new;
end $$;
create trigger fixture_falhar_vinculo_compensacao
before update of compensacao_remocao_id on public.operacoes_grupo_whatsapp
for each row execute function pg_temp.falhar_vinculo_compensacao();

do $$
declare
  grupo constant uuid := 'a9000000-0000-4000-8000-000000000003';
  produto constant uuid := 'a9000000-0000-4000-8000-000000000031';
  produto_matricula uuid := gen_random_uuid();
  matricula uuid;
  telefone text;
  pn text;
  w uuid := gen_random_uuid();
  rival uuid := gen_random_uuid();
  aluno uuid;
  op uuid;
  periodo uuid;
  pagamento uuid;
  destino uuid;
  destino_row public.operacoes_grupo_whatsapp%rowtype;
  c record;
  a record;
  estado public.operacoes_grupo_whatsapp%rowtype;
  evidencia jsonb;
  presente boolean;
  outcome text;
  prazo timestamptz;
begin
  -- A turma base iniciou ha 30 dias; a concessao de compensacao precisa estar vigente.
  insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
  select produto_matricula,t.curso_id,t.id,'Fixture primeira concessao compensatoria','matricula_turma',10,60
  from public.turmas_grupos_whatsapp tg join public.turmas t on t.id=tg.turma_id
  where tg.grupo_whatsapp_id=grupo and tg.ativo;
  for i in 1..12 loop
    aluno:=gen_random_uuid();
    -- Evita identidade ambigua com as fixtures de renovacoes_consolidadas da mesma turma.
    telefone:='+5581700011'||lpad(i::text,2,'0');
    pn:=substring(telefone from 2)||'@s.whatsapp.net';
    insert into public.alunos(id,nome,telefone) values(aluno,'Fixture mutacao '||i,telefone);
    insert into public.participacoes_grupo(aluno_id,grupo_id,status)
      values(aluno,grupo,'remocao_pendente');
    insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status)
      values(aluno,grupo,'remover','pendente') returning id into op;
    select * into strict c from public.reivindicar_remocao_especifica_grupo_whatsapp(w,op,180);
    if i=1 then
      select pagamento_id into strict pagamento from public.registrar_renovacao_acesso(aluno,grupo,produto,'manual','AUD-MUT-1','aprovado');
      if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'autorizar',pn) is distinct from false then
        raise exception 'Pagamento preexistente permitiu remover';
      end if;
      raise notice 'OK RN01: pagamento anterior a autorizacao';
      continue;
    end if;
    if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'autorizar',pn) is distinct from true
       or public.transicionar_mutacao_whatsapp(op,rival,c.lease_token,'iniciar',pn) is distinct from false then
      raise exception 'Autorizacao/isolamento por titular incorreto';
    end if;
    if i=2 then
      select pagamento_id into strict pagamento from public.registrar_renovacao_acesso(aluno,grupo,produto,'manual','AUD-MUT-2','aprovado');
      select * into strict estado from public.operacoes_grupo_whatsapp where id=op;
      if estado.status<>'cancelada' or estado.mutacao_revogada_em is null
        or estado.mutacao_pagamento_conflitante is distinct from pagamento
        or public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'iniciar',pn) is distinct from false then
        raise exception 'Pagamento nao revogou marcador antigo';
      end if;
      raise notice 'OK RN02: pagamento preservado, autorizacao antiga recusada';
      continue;
    end if;
    if i=9 then
      update public.operacoes_grupo_whatsapp set lease_expires_at=now()-interval '1 second' where id=op;
      if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'iniciar',pn) is distinct from false then
        raise exception 'Marcador usou lease expirado';
      end if;
      select * into strict a from public.reivindicar_remocao_especifica_grupo_whatsapp(rival,op,180);
      if a.lease_token is not distinct from c.lease_token then raise exception 'Lease antigo reaproveitado'; end if;
      raise notice 'OK: recuperacao anterior ao marcador com lease novo';
      continue;
    end if;
    if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'iniciar',pn) is distinct from true
       or public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'iniciar',pn) is distinct from false then
      raise exception 'Marcador nao foi autorizacao unica';
    end if;
    if i in (3,4,5,8) then
      select pagamento_id into strict pagamento from public.registrar_renovacao_acesso(aluno,grupo,produto,'manual','AUD-MUT-'||i,'aprovado');
      select * into strict estado from public.operacoes_grupo_whatsapp where id=op;
      if estado.mutacao_pagamento_conflitante is distinct from pagamento or estado.mutacao_inicio_em is null
         or (select status from public.pagamentos where id=pagamento)<>'aprovado' then
        raise exception 'Conflito nao registrado ou pagamento perdido';
      end if;
      select id into strict destino from public.operacoes_grupo_whatsapp where pagamento_id=pagamento;
      if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(rival,destino,240)) then
        raise exception 'Inclusao saiu antes da reconciliacao';
      end if;
    end if;
    if i=12 then
      insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
      select aluno,curso_id,turma_id,produto_matricula,'solicitada' from public.produtos where id=produto_matricula
      returning id into matricula;
      insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada)
      values(aluno,produto_matricula,matricula,10,'aprovado','manual',60) returning id into pagamento;
      select id into strict destino from public.operacoes_grupo_whatsapp where pagamento_id=pagamento;
    end if;
    if i=6 or i=7 then
      prazo:=clock_timestamp()+case when i=6 then interval '2 days' else interval '-1 day' end;
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      values(aluno,grupo,clock_timestamp()-interval '4 days',prazo,case when i=6 then 'ativo' else 'vencido' end)
      returning id into periodo;
    end if;
    if i=10 then
      if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'retorno') is distinct from true then
        raise exception 'Retorno normal nao registrado';
      end if;
      begin
        perform public.confirmar_remocao_grupo_whatsapp(op,rival,c.lease_token,null,'{"membro_ausente_confirmado":true}');
        raise exception 'Confirmacao de outro titular foi aceita';
      exception when raise_exception then
        if sqlerrm not like 'Lease inv%outro worker.' then raise; end if;
      end;
      if public.confirmar_remocao_grupo_whatsapp(op,w,c.lease_token,null,'{"membro_ausente_confirmado":true}') is distinct from true then
        raise exception 'Fluxo normal de remocao falhou';
      end if;
      if (select status from public.operacoes_grupo_whatsapp where id=op)<>'concluida' then
        raise exception 'Remocao normal nao persistiu conclusao';
      end if;
      raise notice 'OK: remocao normal';
      continue;
    end if;
    if i in (5,11) then
      update public.operacoes_grupo_whatsapp set lease_expires_at=clock_timestamp()-interval '1 second' where id=op;
      if exists(select 1 from public.reivindicar_remocao_especifica_grupo_whatsapp(rival,op,180)) then
        raise exception 'Lease vencido fez nova reivindicacao depois do marcador';
      end if;
      if (select status from public.operacoes_grupo_whatsapp where id=op)<>'indeterminada' then
        raise exception 'Expiracao depois do marcador liberou mutacao';
      end if;
    else
      if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'retorno') is distinct from true then
         raise exception 'Retorno externo nao registrado';
      end if;
      perform public.finalizar_operacao_grupo_whatsapp(op,w,c.lease_token,'indeterminada','Fixture de conflito','{}',300);
    end if;
    presente:=i=4;
    evidencia:=jsonb_build_object('consulta_conclusiva',true,'membro_encontrado',presente,
      'grupo_jid','120363790900000001@g.us','aluno_id',aluno,'operacao_id',op,
      'consultado_em',clock_timestamp(),'presenca',case when presente then 'presente' else 'ausente' end,
      'motivo',case when presente then 'identificador_confirmado_no_modo_do_grupo' else 'sem_correspondencia_na_lista_comparavel' end,
      'pn_sha256',encode(sha256(convert_to(pn,'UTF8')),'hex'));
    if i=5 then
      if public.reconciliar_remocao_grupo_whatsapp(op,false,evidencia) is distinct from 'indeterminada'
         or (select compensacao_operacao_id from public.operacoes_grupo_whatsapp where id=op) is not null then
        raise exception 'Consulta liberou operacao externa de termino desconhecido';
      end if;
      raise notice 'OK: sem retorno comprovado, bloqueio persiste apos lease';
      continue;
    end if;
    if i=11 then
      if public.transicionar_mutacao_whatsapp(op,rival,c.lease_token,'retorno') is distinct from false
         or public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'retorno') is distinct from true then
        raise exception 'Retorno tardio nao protegeu titular';
      end if;
      evidencia:=evidencia || jsonb_build_object('consultado_em',clock_timestamp());
    end if;
    if i=8 then update public.grupos_whatsapp set disponivel_no_whatsapp=false where id=grupo; end if;
    if public.reconciliar_remocao_grupo_whatsapp(op,null,'{"consulta_conclusiva":false}') is distinct from 'indeterminada' then
      raise exception 'Presenca inconclusiva liberou reconciliacao';
    end if;
    if i=3 then
      begin
        perform set_config('magika.fixture_falha_compensacao','sim',true);
        perform public.reconciliar_remocao_grupo_whatsapp(op,presente,evidencia);
        raise exception 'Fixture nao interrompeu o vinculo da compensacao';
      exception when sqlstate 'P9012' then null;
      end;
      if (select status from public.operacoes_grupo_whatsapp where id=op)<>'indeterminada'
         or exists(select 1 from public.operacoes_grupo_whatsapp where compensacao_remocao_id=op) then
        raise exception 'Rollback deixou reconciliacao ou compensacao parcial';
      end if;
    end if;
    if public.reconciliar_remocao_grupo_whatsapp(op,presente,evidencia || '{"pn_sha256":"divergente"}'::jsonb)
        is distinct from 'indeterminada' then
      raise exception 'Identidade divergente liberou reconciliacao';
    end if;
    outcome:=public.reconciliar_remocao_grupo_whatsapp(op,presente,evidencia);
    if outcome is distinct from (case when presente then 'cancelada' else 'concluida' end)
       or public.reconciliar_remocao_grupo_whatsapp(op,presente,evidencia) is distinct from outcome then
      raise exception 'Reconciliacao nao foi conclusiva/idempotente';
    end if;
    select * into strict estado from public.operacoes_grupo_whatsapp where id=op;
    if i in (3,12) and estado.compensacao_operacao_id is distinct from destino then
      raise exception 'Concessao existente nao reutilizada na fixture % (status %, tipo %, elegivel %, pendencia %)',
        i, (select status from public.operacoes_grupo_whatsapp where id=destino),
        (select tipo_concessao from public.operacoes_grupo_whatsapp where id=destino),
        (select public.inclusao_elegivel_para_mutacao(o) from public.operacoes_grupo_whatsapp o where id=destino),
        estado.resultado->>'pendencia_compensacao';
    elsif i=6 then
      select * into strict destino_row from public.operacoes_grupo_whatsapp where id=estado.compensacao_operacao_id;
      if destino_row.tipo_concessao<>'reinsercao' or destino_row.periodo_origem_id is distinct from periodo then
        raise exception 'Compensacao de acesso vigente nao reutilizou periodo';
      end if;
    elsif i not in (3,6,12) and estado.compensacao_operacao_id is not null then
      raise exception 'Compensacao indevida no caso %',i;
    end if;
    if (select count(*) from public.operacoes_grupo_whatsapp where compensacao_remocao_id=op) <>
       (case when i in (3,6,12) then 1 else 0 end) then raise exception 'Compensacao duplicada'; end if;
    if i in (3,6,12) then
      select * into strict a from public.reivindicar_inclusao_especifica_grupo_whatsapp(rival,estado.compensacao_operacao_id,240);
      if public.transicionar_mutacao_whatsapp(a.operacao_id,rival,a.lease_token,'autorizar',pn) is distinct from true
         or public.transicionar_mutacao_whatsapp(a.operacao_id,rival,a.lease_token,'iniciar',pn) is distinct from true
         or public.transicionar_mutacao_whatsapp(a.operacao_id,rival,a.lease_token,'retorno') is distinct from true then
        raise exception 'Compensacao nao passou pelo protocolo de mutacao';
      end if;
      perform public.confirmar_inclusao_grupo_whatsapp(a.operacao_id,rival,a.lease_token,null,
        '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}');
      if (select count(*) from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo)<>1
         or (i=6 and (select termina_em from public.periodos_acesso where id=periodo) is distinct from prazo) then
        raise exception 'Compensacao alterou ou duplicou a validade';
      end if;
    end if;
    if i=8 then update public.grupos_whatsapp set disponivel_no_whatsapp=true where id=grupo; end if;
    raise notice 'OK: reconciliacao fixture %, compensacao %',i,estado.compensacao_operacao_id is not null;
  end loop;
end $$;
rollback;
