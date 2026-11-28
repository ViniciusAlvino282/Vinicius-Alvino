begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  administrador uuid := (contexto->>'administrador')::uuid;
  worker uuid := (contexto->>'worker')::uuid;
  item jsonb;
  op uuid;
  prova uuid;
  prova_alheia uuid;
  periodo public.periodos_acesso%rowtype;
  retorno text;
  inicio timestamptz;
  cenario integer;
begin
  for item in select value from jsonb_array_elements(contexto->'renovacoes') where (value->>'cenario')::integer<5 loop
    cenario := (item->>'cenario')::integer;
    op := (item->>'operacao')::uuid;
    inicio := (item->>'inicio')::timestamptz;
    select o.id into strict prova from integracao_privada.observacoes_simuladas o
      join integracao_privada.efeitos_mudanca_simulada e on e.id=o.efeito_id
      where e.operacao_id=op and o.presenca='presente';
    select o.id into prova_alheia from integracao_privada.observacoes_simuladas o
      join integracao_privada.efeitos_mudanca_simulada e on e.id=o.efeito_id
      where e.operacao_id<>op and o.presenca='presente' limit 1;
    if cenario=2 then
      perform pg_sleep(greatest(0,extract(epoch from inicio-clock_timestamp()))+0.03);
      if clock_timestamp()<=inicio then raise exception 'A base ainda está vigente.'; end if;
    elsif cenario=4 then
      -- Projeta o relógio além da cadeia e da validade contratada, sem aguardar dias.
      update public.periodos_acesso set inicio_em=now()-interval '9 days',
        termina_em=now()-interval '5 days',status='vencido' where id=(item->>'base')::uuid;
      update public.operacoes_grupo_whatsapp set renovacao_referencia=renovacao_referencia ||
        jsonb_build_object('inicio',now()-interval '5 days') where id=op;
    end if;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if not public.finalizar_inclusao_integracao(escopo,op,worker,(item->>'lease')::uuid,'indeterminada','Fixture renovação') then
      raise exception 'Não preservou a renovação indeterminada.';
    end if;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
    if public.reconciliar_inclusao_integracao(escopo,op,prova_alheia) is distinct from 'indeterminada' then
      raise exception 'Aceitou prova de outra operação.';
    end if;
    retorno := public.reconciliar_inclusao_integracao(escopo,op,prova);
    if retorno is distinct from (case when cenario=4 then 'indeterminada' else 'concluida' end)
      or public.reconciliar_inclusao_integracao(escopo,op,prova) is distinct from retorno then
      raise exception 'Resultado ou replay incompatível para renovação %. Retorno %.',cenario,retorno;
    end if;
    reset role;
    select * into periodo from public.periodos_acesso where pagamento_id=(item->>'pagamento')::uuid;
    if cenario=4 then
      if found then raise exception 'Cadeia expirada criou período.'; end if;
    elsif not found or periodo.inicio_em is distinct from inicio
      or periodo.termina_em is distinct from inicio+interval '3 days'
      or periodo.renovado_de is distinct from (item->>'anterior')::uuid then
      raise exception 'Período ou predecessor incorreto na renovação %.',cenario;
    end if;
  end loop;
end
$$;
commit;
