
begin;

do $$
declare
  g constant uuid := 'a9000000-0000-4000-8000-000000000003';
  outro constant uuid := 'a9000000-0000-4000-8000-000000000004';
  momento constant timestamptz := clock_timestamp();
  pn constant text := '491760010101@s.whatsapp.net';
  w uuid := gen_random_uuid();
  a uuid;
  b uuid;
  chave uuid;
  op uuid;
  origem uuid;
  extra uuid;
  c record;
  pg public.periodos_acesso%rowtype;
  resposta record;
  replay record;
  evidencia jsonb;
  conclusiva constant jsonb := '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}';
  i integer;
  n integer;
begin
  for i in 1..25 loop
    a:=gen_random_uuid();
    chave:=gen_random_uuid();
    insert into public.alunos(id,nome,telefone) values(a,'Fixture vigencia '||i,'+491760010101');
    insert into public.participacoes_grupo(aluno_id,grupo_id,status) values(a,g,'removido');
    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      values(a,g,momento-interval '1 day',momento+interval '1 day','ativo') returning id into origem;
    if i in (2,6,10,16,17) then
      update public.periodos_acesso set inicio_em=momento+interval '1 day',termina_em=momento+interval '2 days',
        status=case when i=10 then 'ativo' else 'agendado' end where id=origem;
    end if;
    if i in (5,6) then
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      values(a,g,case when i=5 then momento+interval '2 days' else momento-interval '3 days' end,
        case when i=5 then momento+interval '3 days' else momento-interval '2 days' end,
        case when i=5 then 'agendado' else 'vencido' end);
    end if;
    if i=11 or i=12 then
      if i=12 then
        b:=gen_random_uuid();
        insert into public.alunos(id,nome,telefone) values(b,'Outra pessoa fixture','+491760010102');
      end if;
      update public.periodos_acesso set aluno_id=case when i=12 then b else a end,
        grupo_id=case when i=11 then outro else g end where id=origem;
      begin
        perform public.solicitar_reinsercao_grupo_whatsapp(a,g,origem,chave);
        raise exception 'Vinculo divergente aceito';
      exception when raise_exception then
        if sqlerrm not like 'Per%odo original n%o pertence%' then raise; end if;
      end;
      raise notice 'R%: periodo de outro aluno ou grupo bloqueado',lpad(i::text,2,'0');
      continue;
    end if;
    if i=13 then
      -- Pagamento aprovado, sem vig?ncia no grupo solicitado.
      update public.periodos_acesso set status='vencido',termina_em=momento-interval '1 hour' where id=origem;
      insert into public.pagamentos(aluno_id,produto_id,grupo_id,valor,status,provedor,comprado_em)
        values(a,'a9000000-0000-4000-8000-000000000031',g,10,'aprovado','manual',momento);
      begin
        perform public.solicitar_reinsercao_grupo_whatsapp(a,g,origem,chave);
        raise exception 'Pagamento foi tratado como reinsercao vigente';
      exception when raise_exception then
        if sqlerrm not like 'Per%odo original sem validade%' then raise; end if;
      end;
      raise notice 'R13: pagamento sem periodo vigente nao autoriza reinsercao';
      continue;
    end if;
    select operacao_id into strict op from public.solicitar_reinsercao_grupo_whatsapp(a,g,origem,chave);
    if i in (2,6,10,16,17) then
      if (select agendada_para from public.operacoes_grupo_whatsapp where id=op)
        is distinct from (select inicio_em from public.periodos_acesso where id=origem)
        or exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240)) then
        raise exception 'Periodo futuro reivindicado ou agendamento perdido';
      end if;
      if i not in (16,17) then
        raise notice 'R%: futura pendente; zero leases e zero efeitos externos',lpad(i::text,2,'0');
        continue;
      end if;
      -- Deslocamento controlado da fixture, sem espera de rel?gio.
      update public.operacoes_grupo_whatsapp set agendada_para=now() where id=op;
      update public.periodos_acesso set inicio_em=momento-interval '1 second',
        status=case when i=17 then 'cancelado' else 'agendado' end where id=origem;
    end if;
    if i in (3,8,21) then update public.periodos_acesso set termina_em=momento where id=origem; end if;
    if i=4 then update public.periodos_acesso set status='cancelado' where id=origem; end if;
    if i in (7,9) then update public.periodos_acesso set inicio_em=momento,
      status=case when i=9 then 'agendado' else 'ativo' end where id=origem; end if;
    if i in (7,8) then
      select * into strict pg from public.periodos_acesso where id=origem;
      if public.periodo_vigente_para_reinsercao(pg,momento) is distinct from (i=7) then
        raise exception 'Fronteira temporal incorreta R%',i;
      end if;
    end if;
    if i=14 then update public.grupos_whatsapp set autorizado=false where id=g; end if;
    if i in (3,4,8,14,17,21) then
      if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240)) then
        raise exception 'Reivindicacao inelegivel R%',i;
      end if;
      if i=14 then update public.grupos_whatsapp set autorizado=true where id=g; end if;
      raise notice 'R%: reivindicacao bloqueada',lpad(i::text,2,'0');
      continue;
    end if;
    select * into strict c from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240);
    if i=15 then
      if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'autorizar',null) is distinct from false then
        raise exception 'Identidade inconclusiva autorizada';
      end if;
      raise notice 'R15: marcador nao autorizado sem identidade';
      continue;
    end if;
    if i=22 then update public.periodos_acesso set termina_em=momento where id=origem; end if;
    if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'autorizar',pn) is distinct from (i<>22) then
      raise exception 'Autorizacao inesperada R%',i;
    end if;
    if i=22 then
      raise notice 'R22: vigencia expirada entre reivindicacao e autorizacao';
      continue;
    end if;
    if i=23 then update public.periodos_acesso set termina_em=momento where id=origem; end if;
    if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'iniciar',pn) is distinct from (i<>23) then
      raise exception 'Marcador inesperado R%',i;
    end if;
    if i=23 then
      raise notice 'R23: vigencia expirada entre autorizacao e marcador';
      continue;
    end if;
    if i in (24,25) then
      update public.periodos_acesso set termina_em=momento where id=origem;
      if i=25 then
        if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'retorno') is distinct from true then
          raise exception 'Retorno tardio perdido';
        end if;
        begin
          perform public.confirmar_inclusao_grupo_whatsapp(op,w,c.lease_token,null,conclusiva);
          raise exception 'Confirmacao estendeu periodo vencido';
        exception when raise_exception then
          if sqlerrm not like 'Periodo original nao esta vigente%' then raise; end if;
        end;
      end if;
      perform public.finalizar_operacao_grupo_whatsapp(op,w,c.lease_token,'indeterminada','Fixture','{}',300);
      evidencia:=jsonb_build_object('consulta_conclusiva',true,'membro_encontrado',i=25,
        'grupo_jid','120363790900000001@g.us','operacao_id',op,'aluno_id',a,'consultado_em',clock_timestamp(),
        'presenca',case when i=25 then 'presente' else 'ausente' end,
        'motivo',case when i=25 then 'identificador_confirmado_no_modo_do_grupo' else 'sem_correspondencia_na_lista_comparavel' end,
        'pn_sha256',encode(sha256(convert_to(pn,'UTF8')),'hex'));
      if public.reconciliar_inclusao_grupo_whatsapp(op,i=25,evidencia) is distinct from 'indeterminada'
         or (select count(*) from public.periodos_acesso where aluno_id=a and grupo_id=g)<>1 then
        raise exception 'Reconciliacao dispensou protecao ou criou periodo R%',i;
      end if;
      if i=25 and not exists(select 1 from public.operacoes_grupo_whatsapp
        where id=op and resultado ? 'efeito_externo_sem_vigencia') then raise exception 'Efeito externo nao registrado'; end if;
      raise notice 'R%: estado indeterminado preservado; nenhum periodo adicional',i;
      continue;
    end if;
    select * into strict pg from public.periodos_acesso where id=origem;
    select count(*) into n from public.periodos_acesso where aluno_id=a and grupo_id=g;
    if public.transicionar_mutacao_whatsapp(op,w,c.lease_token,'retorno') is distinct from true then
      raise exception 'Retorno de fixture rejeitado';
    end if;
    select * into strict resposta from public.confirmar_inclusao_grupo_whatsapp(op,w,c.lease_token,null,conclusiva);
    select * into strict replay from public.confirmar_inclusao_grupo_whatsapp(op,w,c.lease_token,null,conclusiva);
    if resposta.periodo_acesso_id is distinct from origem or resposta.inicio_em is distinct from pg.inicio_em
      or resposta.termina_em is distinct from pg.termina_em or to_jsonb(resposta) is distinct from to_jsonb(replay)
      or (select count(*) from public.periodos_acesso where aluno_id=a and grupo_id=g)<>n then
      raise exception 'Reinsercao alterou contrato ou reenvio R%',i;
    end if;
    raise notice 'R%: origem, datas e quantidade preservadas; reenvio identico',lpad(i::text,2,'0');
  end loop;
end $$;


do $$
declare
  g constant uuid := 'a9000000-0000-4000-8000-000000000003';
  pn constant text := '491760010103@s.whatsapp.net';
  w uuid := gen_random_uuid();
  a uuid;
  rem uuid;
  comp uuid;
  periodo uuid;
  concorrente uuid;
  c record;
  evidencia jsonb;
  inicio timestamptz;
  fim timestamptz;
  i integer;
begin
  for i in 27..32 loop
    a:=gen_random_uuid();
    insert into public.alunos(id,nome,telefone) values(a,'Compensacao fixture '||i,'+491760010103');
    insert into public.participacoes_grupo(aluno_id,grupo_id,status) values(a,g,'remocao_pendente');
    insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status)
      values(a,g,'remover','pendente') returning id into rem;
    select * into strict c from public.reivindicar_remocao_especifica_grupo_whatsapp(w,rem,180);
    if public.transicionar_mutacao_whatsapp(rem,w,c.lease_token,'autorizar',pn) is distinct from true
       or public.transicionar_mutacao_whatsapp(rem,w,c.lease_token,'iniciar',pn) is distinct from true then
      raise exception 'Remocao de fixture nao iniciou';
    end if;
    inicio:=clock_timestamp()+case when i in (29,31) then interval '1 day' else interval '-2 days' end;
    fim:=clock_timestamp()+case when i=30 then interval '-1 day' else interval '2 days' end;
    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
      values(a,g,inicio,fim,case when i=30 then 'vencido' when i in (29,31) then 'agendado' else 'ativo' end)
      returning id into periodo;
    if i=27 then
      begin
        perform public.solicitar_reinsercao_grupo_whatsapp(a,g,periodo,gen_random_uuid());
        raise exception 'Remocao incompat?vel nao bloqueou solicitacao';
      exception when raise_exception then
        if sqlerrm not like 'Existe remo%o em processamento%' then raise; end if;
      end;
      raise notice 'R27: remocao iniciada bloqueou reinsercao concorrente';
      continue;
    end if;
    if public.transicionar_mutacao_whatsapp(rem,w,c.lease_token,'retorno') is distinct from true then
      raise exception 'Retorno de remocao nao gravado';
    end if;
    perform public.finalizar_operacao_grupo_whatsapp(rem,w,c.lease_token,'indeterminada','Fixture','{}',300);
    evidencia:=jsonb_build_object('consulta_conclusiva',true,'membro_encontrado',false,'presenca','ausente',
      'grupo_jid','120363790900000001@g.us','operacao_id',rem,'aluno_id',a,'consultado_em',clock_timestamp(),
      'motivo','sem_correspondencia_na_lista_comparavel','pn_sha256',encode(sha256(convert_to(pn,'UTF8')),'hex'));
    if public.reconciliar_remocao_grupo_whatsapp(rem,false,evidencia) is distinct from 'concluida' then
      raise exception 'Remocao nao reconciliada';
    end if;
    select compensacao_operacao_id into comp from public.operacoes_grupo_whatsapp where id=rem;
    if i=30 then
      if comp is not null then raise exception 'Compensacao vencida criada'; end if;
      raise notice 'R30: nenhum periodo vigente ou futuro, nenhuma compensacao';
      continue;
    end if;
    if not exists(select 1 from public.operacoes_grupo_whatsapp
      where id=comp and compensacao_remocao_id=rem and periodo_origem_id=periodo) then
      raise exception 'Vinculo compensatorio perdido R%',i;
    end if;
    if i in (29,31) then
      if (select agendada_para from public.operacoes_grupo_whatsapp where id=comp) is distinct from inicio
        or public.proxima_compensacao_whatsapp() is not distinct from comp
        or exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,comp,240)) then
        raise exception 'Compensacao futura reivindicada ou sem agendamento';
      end if;
      if i=29 then
        raise notice 'R29: compensacao vinculada aguarda inicio; nenhum lease';
        continue;
      end if;
      update public.operacoes_grupo_whatsapp set agendada_para=now() where id=comp;
      update public.periodos_acesso set inicio_em=clock_timestamp()-interval '1 second' where id=periodo
        returning inicio_em into inicio;
    end if;
    if i=32 then
      insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status)
        values(a,g,'remover','indeterminada') returning id into concorrente;
      if public.proxima_compensacao_whatsapp() is not distinct from comp
         or exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,comp,240)) then
        raise exception 'Compensacao passou por operacao indeterminada';
      end if;
      raise notice 'R32: compensacao bloqueada por operacao indeterminada';
      continue;
    end if;
    select * into strict c from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,comp,240);
    if public.transicionar_mutacao_whatsapp(comp,w,c.lease_token,'autorizar',pn) is distinct from true
      or public.transicionar_mutacao_whatsapp(comp,w,c.lease_token,'iniciar',pn) is distinct from true
      or public.transicionar_mutacao_whatsapp(comp,w,c.lease_token,'retorno') is distinct from true then
      raise exception 'Compensacao nao iniciou depois da vigencia';
    end if;
    perform public.confirmar_inclusao_grupo_whatsapp(comp,w,c.lease_token,null,
      '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"consulta_posterior_confirmada":true}');
    if not exists(select 1 from public.periodos_acesso where id=periodo and inicio_em=inicio and termina_em=fim)
       or (select count(*) from public.periodos_acesso where aluno_id=a and grupo_id=g)<>1 then
      raise exception 'Compensacao alterou o contrato';
    end if;
    raise notice 'R%: compensacao com vigencia confirmada preservou contrato',i;
  end loop;
end $$;


do $$
declare
  g constant uuid := 'a9000000-0000-4000-8000-000000000003';
  pr constant uuid := 'a9000000-0000-4000-8000-000000000031';
  a uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  op uuid;
  pagamento uuid;
  claim record;
  r record;
  antes jsonb;
  evid constant jsonb := '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true}';
begin
  insert into public.alunos(id,nome,telefone) values(a,'Renovacao ja concedida fixture','+491760010105');
  select pagamento_id into strict pagamento from public.registrar_renovacao_acesso(
    a,g,pr,'manual','FIXTURE-REINSERCAO-JA-CONCEDIDA','aprovado');
  select id into strict op from public.operacoes_grupo_whatsapp where pagamento_id=pagamento;
  select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240);
  select * into strict r from public.confirmar_inclusao_grupo_whatsapp(op,w,claim.lease_token,null,evid);
  update public.periodos_acesso set inicio_em=clock_timestamp()+interval '7 days',
    termina_em=clock_timestamp()+interval '10 days',status='agendado'
  where id=r.periodo_acesso_id;
  select to_jsonb(p) into strict antes from public.periodos_acesso p where id=r.periodo_acesso_id;
  update public.participacoes_grupo set status='removido',saiu_em=clock_timestamp() where aluno_id=a and grupo_id=g;
  update public.operacoes_grupo_whatsapp set status='pendente' where id=op;
  if exists(select 1 from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,op,240)) then
    raise exception 'Renovacao ja concedida contornou a vigencia';
  end if;
  if (select to_jsonb(p) from public.periodos_acesso p where id=r.periodo_acesso_id) is distinct from antes
    or (select count(*) from public.periodos_acesso where pagamento_id=pagamento)<>1
    or not exists(select 1 from public.pagamentos where id=pagamento and status='aprovado')
    or not exists(select 1 from public.operacoes_grupo_whatsapp where id=op and status='pendente'
      and agendada_para=(antes->>'inicio_em')::timestamptz and ultimo_erro='periodo_existente_aguardando_vigencia') then
    raise exception 'Agendamento alterou o periodo ou o pagamento';
  end if;
  raise notice 'Controle renovacao ja concedida: um pagamento, um periodo original e agendamento sem lease';
end $$;

rollback;
