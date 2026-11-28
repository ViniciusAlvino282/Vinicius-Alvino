begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  escopo uuid := (contexto->>'execucao')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  rival uuid := (contexto->>'rival')::uuid;
  worker uuid := (contexto->>'worker')::uuid;
  grupo uuid;
  turma record;
  produto uuid;
  aluno uuid;
  base uuid;
  sucessor uuid;
  pagamento uuid;
  operacao uuid;
  lease uuid;
  pn text;
  fim_base timestamptz;
  inicio_esperado timestamptz;
  itens jsonb := '[]';
begin
  select o.grupo_whatsapp_id,t.id,t.curso_id into strict turma
    from public.operacoes_criacao_grupo_whatsapp o join public.turmas t on t.id=o.turma_id
    where o.id=(contexto->'criacao'->0->>'operacao_id')::uuid;
  grupo := turma.grupo_whatsapp_id;
  insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
    values (turma.curso_id,turma.id,'Renovação do fechamento','periodo_acesso',3,escopo) returning id into produto;
  for cenario in 1..7 loop
    pn := '55819100900'||cenario;
    insert into public.alunos(nome,telefone,execucao_integracao_id)
      values ('Fixture de renovação','+'||pn,escopo) returning id into aluno;
    fim_base := clock_timestamp() + case when cenario=2 then interval '8 seconds' else interval '1 day' end;
    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,execucao_integracao_id)
      values (aluno,grupo,clock_timestamp()-interval '2 days',fim_base,'ativo',escopo) returning id into base;
    insert into public.pagamentos(aluno_id,grupo_id,produto_id,valor,status,execucao_integracao_id)
      values (aluno,grupo,produto,1,'aprovado',escopo) returning id into pagamento;
    select id into strict operacao from public.operacoes_grupo_whatsapp
      where pagamento_id=pagamento and periodo_base_id=base and tipo_concessao='renovacao';
    sucessor := base;
    inicio_esperado := fim_base;
    if cenario=3 then
      inicio_esperado := fim_base+interval '1 day';
      insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status,renovado_de,execucao_integracao_id)
        values (aluno,grupo,fim_base,inicio_esperado,'agendado',base,escopo) returning id into sucessor;
    end if;
    pn := pn||'@s.whatsapp.net';
    lease := null;
    if cenario<>5 then
      execute 'set local role magika_integracao';
      perform set_config('request.jwt.claims',jsonb_build_object('sub',
        case when cenario<5 then titular else rival end,'role','magika_integracao')::text,true);
      select lease_token into strict lease from public.reivindicar_inclusao_integracao(escopo,worker,operacao);
      if not public.transicionar_inclusao_integracao(escopo,operacao,worker,lease,'autorizar',pn)
        or (cenario<>6 and not public.transicionar_inclusao_integracao(escopo,operacao,worker,lease,'iniciar',pn)) then
        raise exception 'Marcadores ausentes na renovação %.',cenario;
      end if;
      reset role;
    end if;
    itens := itens || jsonb_build_array(jsonb_build_object('cenario',cenario,'operacao',operacao,'lease',lease,
      'pagamento',pagamento,'base',base,'anterior',sucessor,'inicio',inicio_esperado,'pn',pn));
  end loop;
  update auditoria_transporte.contexto set dados=dados || jsonb_build_object('renovacoes',itens);
end
$$;
commit;
