begin;

do $$
declare
  administrador uuid := gen_random_uuid();
  execucao_a uuid := gen_random_uuid();
  execucao_b uuid := gen_random_uuid();
  curso_a uuid := gen_random_uuid();
  turma_a uuid := gen_random_uuid();
  aluno_a uuid := gen_random_uuid();
  aluno_b uuid := gen_random_uuid();
  matricula_a uuid := gen_random_uuid();
  pagamento_a uuid := gen_random_uuid();
  curso_operacional uuid := gen_random_uuid();
  tabela text;
  vinculo text;
begin
  insert into auth.users (id) values (administrador);
  insert into integracao_privada.identidades (usuario_id, papel)
    values (administrador, 'administrador');
  insert into integracao_privada.execucoes (id, nome, criada_por)
    values (execucao_a, 'Escopo A', administrador), (execucao_b, 'Escopo B', administrador);

  begin
    insert into public.cursos (nome, formato, execucao_integracao_id)
      values ('Fixture bloqueada', 'turma', execucao_a);
    raise exception 'Fixture foi habilitada antes dos consumidores';
  exception when check_violation then
    get stacked diagnostics vinculo = constraint_name;
    if vinculo <> 'integracao_bloqueada' then raise; end if;
  end;

  -- Abre apenas o necessário para testar as constraints, com rollback de
  -- todos os dados e DDL. O fluxo real de pagamento está fora deste teste.
  foreach tabela in array array['cursos', 'turmas', 'alunos', 'matriculas', 'pagamentos', 'periodos_acesso'] loop
    execute format('alter table public.%I drop constraint integracao_bloqueada', tabela);
  end loop;

  insert into public.cursos (id, nome, formato, execucao_integracao_id)
    values (curso_a, 'Curso A', 'turma', execucao_a),
           (curso_operacional, 'Controle operacional', 'turma', null);
  insert into public.turmas (id, curso_id, nome, execucao_integracao_id)
    values (turma_a, curso_a, 'Turma A', execucao_a);
  insert into public.alunos (id, nome, execucao_integracao_id)
    values (aluno_a, 'Aluno A', execucao_a), (aluno_b, 'Aluno B', execucao_b);
  insert into public.matriculas (id, aluno_id, curso_id, turma_id, status, execucao_integracao_id)
    values (matricula_a, aluno_a, curso_a, turma_a, 'solicitada', execucao_a);
  insert into public.pagamentos (id, aluno_id, matricula_id, valor, execucao_integracao_id)
    values (pagamento_a, aluno_a, matricula_a, 1, execucao_a);

  begin
    insert into public.turmas (curso_id, nome) values (curso_a, 'Produção para A');
    raise exception 'Produção vinculada a integração';
  exception when foreign_key_violation then
    get stacked diagnostics vinculo = constraint_name;
    if vinculo <> 'escopo_curso_id' then raise; end if;
  end;

  begin
    insert into public.turmas (curso_id, nome, execucao_integracao_id)
      values (curso_operacional, 'A para produção', execucao_a);
    raise exception 'Integração vinculada a produção';
  exception when foreign_key_violation then
    get stacked diagnostics vinculo = constraint_name;
    if vinculo <> 'escopo_curso_id' then raise; end if;
  end;

  begin
    insert into public.matriculas (aluno_id, curso_id, turma_id, execucao_integracao_id)
      values (aluno_b, curso_a, turma_a, execucao_a);
    raise exception 'Execução A aceitou aluno de B';
  exception when foreign_key_violation then
    get stacked diagnostics vinculo = constraint_name;
    if vinculo <> 'escopo_aluno_id' then raise; end if;
  end;

  begin
    insert into public.periodos_acesso (aluno_id, pagamento_id, termina_em, execucao_integracao_id)
      values (aluno_b, pagamento_a, now() + interval '1 day', execucao_b);
    raise exception 'Execução B aceitou pagamento de A';
  exception when foreign_key_violation then
    get stacked diagnostics vinculo = constraint_name;
    if vinculo <> 'escopo_pagamento_id' then raise; end if;
  end;

  begin
    update public.alunos set execucao_integracao_id = execucao_a where id = aluno_b;
    raise exception 'Escopo alterado depois da criação';
  exception when check_violation then
    if sqlerrm <> 'O escopo da fixture e imutavel.' then raise; end if;
  end;

  insert into public.periodos_acesso (aluno_id, pagamento_id, termina_em, execucao_integracao_id)
    values (aluno_a, pagamento_a, now() + interval '1 day', execucao_a);
  delete from public.pagamentos where id = pagamento_a;
  if not exists (select 1 from public.periodos_acesso
    where aluno_id = aluno_a and pagamento_id is null and execucao_integracao_id = execucao_a) then
    raise exception 'SET NULL perdeu o escopo da execução';
  end if;

  raise notice 'Escopo persistente: bloqueio, vínculos cruzados, imutabilidade e SET NULL verificados.';
end;
$$;

rollback;
