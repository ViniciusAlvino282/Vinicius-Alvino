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
  lease uuid;
  periodo uuid;
  vencimento timestamptz;
  prova uuid;
  qtd integer;
begin
  for item in select value from jsonb_array_elements(contexto->'compensacoes') loop
    op := (item->>'compensacao')::uuid;
    lease := (item->>'lease')::uuid;
    select o.id into strict prova from integracao_privada.efeitos_mudanca_simulada e
      join integracao_privada.observacoes_simuladas o on o.efeito_id=e.id
      where e.operacao_id=op and e.execucao_id=escopo and o.presenca='presente';
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if not public.finalizar_inclusao_integracao(escopo,op,worker,lease,'indeterminada','Resposta perdida') then
      raise exception 'Inclusão compensatória não preservada como indeterminada.';
    end if;
    perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
    if public.reconciliar_inclusao_integracao(escopo,op,prova) is distinct from 'concluida'
      or public.reconciliar_inclusao_integracao(escopo,op,prova) is distinct from 'concluida' then
      raise exception 'Reconciliação ou replay da compensação recusados.';
    end if;
    reset role;
    select (resultado->'confirmacoes'->-1->>'periodo_acesso_id')::uuid,
      (resultado->'confirmacoes'->-1->>'termina_em')::timestamptz
      into strict periodo,vencimento from public.operacoes_grupo_whatsapp
      where id=op and executor_integracao_lease_id=titular
        and resultado->'reconciliacao_mutacao'->>'administrador_id'=administrador::text;
    select count(*) into qtd from public.periodos_acesso p
      join public.operacoes_grupo_whatsapp o on o.aluno_id=p.aluno_id and o.grupo_id=p.grupo_id
      where o.id=op;
    if item->>'pagamento' is not null then
      if qtd<>(item->>'contagem')::int+1 or not exists(select 1 from public.periodos_acesso p
          where p.id=periodo and p.execucao_integracao_id=escopo and p.pagamento_id=(item->>'pagamento')::uuid) then
        raise exception 'Pagamento novo não gerou exatamente um período no escopo.';
      end if;
    elsif qtd<>(item->>'contagem')::int or periodo is distinct from (item->>'periodo')::uuid
      or vencimento is distinct from (item->>'vencimento')::timestamptz then
      raise exception 'Reinserção compensatória alterou o período original.';
    end if;
  end loop;
end
$$;
commit;
