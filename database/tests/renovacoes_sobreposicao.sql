-- Requer renovacoes_sobreposicao_fixture.sql no banco local isolado.
begin;
do $$
declare
  grupo constant uuid := 'a9000000-0000-4000-8000-000000000003';
  outro_grupo constant uuid := 'a9000000-0000-4000-8000-000000000004';
  fuso constant text := 'America/New_York';
  w constant uuid := gen_random_uuid();
  evid constant jsonb := '{"consulta_whatsapp_confirmada":true,"membro_encontrado":true,"membro_ja_estava_no_grupo":true}';
  aluno uuid;
  base public.periodos_acesso%rowtype;
  predecessor uuid;
  produtos uuid[];
  pags uuid[];
  ops uuid[];
  resultado record;
  repetido record;
  claim record;
  inicio timestamptz;
  fim timestamptz;
  fim_original timestamptz;
  remocao uuid;
  pagamento_expira uuid;
  pagamento_com_periodo uuid;
  periodo_existente uuid;
  cred_remocao uuid;
  reinsercao uuid;
  s integer;
  i integer;
begin
  select array_agg(id order by duracao_dias) into produtos from public.produtos where nome in ('Renovacao 1','Renovacao 2','Renovacao 3') and tipo='periodo_acesso';

  for s in 1..2 loop
    aluno:=('a9100000-0000-4000-8000-'||lpad(s::text,12,'0'))::uuid;
    select * into strict base from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo;
    select termina_em into strict fim_original from public.periodos_acesso where aluno_id=aluno and grupo_id=outro_grupo;
    pags:=array[]::uuid[]; ops:=array[]::uuid[];
    for i in 1..(case when s=1 then 1 else 3 end) loop
      select * into strict resultado from public.registrar_renovacao_acesso(aluno,grupo,produtos[i],'manual','AUD-SEQUENCIA-'||s||'-'||i,'aprovado');
      if resultado.periodo_acesso_id is not null then raise exception 'Periodo concedido antes da presenca'; end if;
      pags:=array_append(pags,resultado.pagamento_id);
      select id into strict resultado from public.operacoes_grupo_whatsapp where pagamento_id=pags[i] and grupo_id=grupo;
      ops:=array_append(ops,resultado.id);
      update public.pagamentos set pago_em=now()-make_interval(days=>4-i) where id=pags[i];
    end loop;
    if exists(select 1 from public.periodos_acesso where pagamento_id=any(pags))
      or (select count(*) from public.operacoes_grupo_whatsapp where pagamento_id=any(pags) and periodo_base_id=base.id and grupo_id=grupo) <> cardinality(pags) then
      raise exception 'Compra antecipou periodo ou perdeu base/grupo contratado';
    end if;
    if (select pagamento_id from public.registrar_renovacao_acesso(aluno,grupo,produtos[1],'manual','AUD-SEQUENCIA-'||s||'-1','aprovado')) is distinct from pags[1] then
      raise exception 'Reenvio da compra alterou pagamento';
    end if;

    inicio:=base.termina_em; predecessor:=base.id;
    foreach i in array (case when s=1 then array[1] else array[3,1,2] end) loop
      select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,ops[i],240);
      select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(ops[i],w,claim.lease_token,null,evid);
      fim:=((inicio at time zone fuso)+make_interval(days=>i)) at time zone fuso;
      if resultado.inicio_em is distinct from inicio or resultado.termina_em is distinct from fim
         or not exists(select 1 from public.periodos_acesso where id=resultado.periodo_acesso_id
             and renovado_de=predecessor and pagamento_id=pags[i] and grupo_id=grupo) then
        raise exception 'Periodo ou predecessor efetivo divergente (cenario %, pagamento %)',s,i;
      end if;
      select * into strict repetido from public.confirmar_inclusao_grupo_whatsapp(ops[i],w,claim.lease_token,null,evid);
      if to_jsonb(repetido) is distinct from to_jsonb(resultado)
         or (select jsonb_array_length(o.resultado->'confirmacoes') from public.operacoes_grupo_whatsapp o where o.id=ops[i]) <> 1 then
        raise exception 'Reenvio de confirmacao nao foi idempotente';
      end if;
      begin
        perform public.confirmar_inclusao_grupo_whatsapp(ops[i],w,gen_random_uuid(),null,evid);
        raise exception 'Confirmacao concluida aceitou credencial incorreta';
      exception when raise_exception then
        if sqlerrm not like 'Lease invalido%' then raise; end if;
      end;
      inicio:=fim; predecessor:=resultado.periodo_acesso_id;
    end loop;
    if (select pagamento_id from public.registrar_renovacao_acesso(aluno,grupo,produtos[1],'manual','AUD-SEQUENCIA-'||s||'-1','aprovado')) is distinct from pags[1]
       or (select count(*) from public.periodos_acesso where pagamento_id=any(pags) and grupo_id=grupo)<>cardinality(pags)
       or (select count(*) from public.operacoes_grupo_whatsapp where pagamento_id=any(pags) and periodo_base_id=base.id)<>cardinality(pags)
       or exists(select 1 from public.periodos_acesso where pagamento_id=any(pags) and grupo_id<>grupo)
       or (select termina_em from public.periodos_acesso where aluno_id=aluno and grupo_id=outro_grupo) is distinct from fim_original
       or inicio is distinct from (((base.termina_em at time zone fuso)+make_interval(days=>case when s=1 then 1 else 6 end)) at time zone fuso)
       or exists(select 1 from public.periodos_acesso a join public.periodos_acesso b on a.id<b.id and a.aluno_id=b.aluno_id and a.grupo_id=b.grupo_id
           where a.aluno_id=aluno and a.grupo_id=grupo and tstzrange(a.inicio_em,a.termina_em,'[)') && tstzrange(b.inicio_em,b.termina_em,'[)')) then
      raise exception 'Sobreposicao, duplicidade, duracao acumulada incorreta ou grupo indevido';
    end if;
    if s=1 and inicio-base.termina_em=interval '24 hours' then
      raise exception 'Fixture deixou de testar mudanca de horario de verao';
    end if;
    raise notice 'APROVADO: cenario %, duracao % dias locais, de % ate %',s,case when s=1 then 1 else 6 end,base.termina_em,inicio;
  end loop;

  aluno:='a9100000-0000-4000-8000-000000000003';
  select pagamento_id into strict pagamento_expira from public.registrar_renovacao_acesso(aluno,grupo,produtos[1],'manual','AUD-BASE-EXPIRA','aprovado');
  select id,periodo_base_id into strict resultado from public.operacoes_grupo_whatsapp where pagamento_id=pagamento_expira and grupo_id=grupo;
  select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,resultado.id,240);
  update public.periodos_acesso set termina_em=clock_timestamp()-interval '1 second' where id=resultado.periodo_base_id;
  -- Mesmo sem período vigente no grupo, a renovação pendente ainda bloqueia a remoção.
  update public.participacoes_grupo set status='remocao_pendente' where aluno_id=aluno and grupo_id=grupo;
  insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,tipo_concessao)
    values(aluno,grupo,'remover','pendente','primeira_concessao') returning id into remocao;
  if exists(select 1 from public.reivindicar_remocao_especifica_grupo_whatsapp(w,remocao,180)) then
    raise exception 'Renovacao pendente permitiu reivindicar remocao';
  end if;
  cred_remocao:=gen_random_uuid();
  update public.operacoes_grupo_whatsapp set status='processando',worker_id=w,lease_token=cred_remocao,lease_expires_at=now()+interval '3 minutes' where id=remocao;
  begin
    perform public.confirmar_remocao_grupo_whatsapp(remocao,w,cred_remocao,null,'{"membro_ausente_confirmado":true}'::jsonb);
    raise exception 'Renovacao pendente permitiu confirmar remocao';
  exception when raise_exception then
    if sqlerrm not like 'Existe concess%bloqueada.' then raise; end if;
  end;

  update public.operacoes_grupo_whatsapp set status='cancelada',worker_id=null,lease_token=null,lease_expires_at=null where id=remocao;
  select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(claim.operacao_id,w,claim.lease_token,null,evid);
  if resultado.periodo_acesso_id is null
     or (select periodo_base_id from public.operacoes_grupo_whatsapp where id=claim.operacao_id) is distinct from claim.periodo_base_id then
    raise exception 'Base vencida invalidou direito adquirido ou perdeu referencia';
  end if;

  aluno:='a9100000-0000-4000-8000-000000000004';
  select * into strict base from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo;
  update public.participacoes_grupo set status='removido',saiu_em=now() where aluno_id=aluno and grupo_id=grupo;
  select operacao_id into strict reinsercao from public.solicitar_reinsercao_grupo_whatsapp(aluno,grupo,base.id,gen_random_uuid());
  select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,reinsercao,240);
  select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(reinsercao,w,claim.lease_token,null,evid);
  if resultado.foi_reinsercao is distinct from true or resultado.periodo_acesso_id is distinct from base.id
     or (select count(*) from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo)<>1
     or not exists(select 1 from public.periodos_acesso where id=base.id and inicio_em=base.inicio_em and termina_em=base.termina_em) then
    raise exception 'Reinsercao alterou a validade original';
  end if;

  -- Fixture administrativa: h? um per?odo legado para um pagamento cuja
  -- opera??o ainda n?o foi conclu?da. A confirma??o deve reutiliz?-lo.
  aluno:='a9100000-0000-4000-8000-000000000007';
  select * into strict base from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo;
  select pagamento_id into strict pagamento_com_periodo
  from public.registrar_renovacao_acesso(aluno,grupo,produtos[1],'manual','AUD-PERIODO-EXISTENTE','aprovado');
  inicio:=base.termina_em;
  fim:=((inicio at time zone fuso)+interval '1 day') at time zone fuso;
  insert into public.periodos_acesso(aluno_id,grupo_id,pagamento_id,inicio_em,termina_em,status,renovado_de)
  values(aluno,grupo,pagamento_com_periodo,inicio,fim,'agendado',base.id)
  returning id into periodo_existente;
  select id into strict resultado from public.operacoes_grupo_whatsapp where pagamento_id=pagamento_com_periodo and grupo_id=grupo;
  select * into strict claim from public.reivindicar_inclusao_especifica_grupo_whatsapp(w,resultado.id,240);
  select * into strict resultado from public.confirmar_inclusao_grupo_whatsapp(resultado.id,w,claim.lease_token,null,evid);
  if resultado.periodo_acesso_id is distinct from periodo_existente
     or resultado.inicio_em is distinct from inicio or resultado.termina_em is distinct from fim
     or (select count(*) from public.periodos_acesso where aluno_id=aluno and grupo_id=grupo)<>2 then
    raise exception 'Confirmacao substituiu periodo ja concedido';
  end if;

  raise notice 'APROVADO: periodo ja concedido foi reutilizado sem alterar datas.';
  raise notice 'APROVADO: base venceu apos reivindicacao, remocao bloqueada por renovacao e reinsercao preservada.';
end $$;
rollback;
