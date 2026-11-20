-- Executar SOMENTE no Supabase atual do Magika-CRM com autorizacao para fixtures ficticias.
-- Nunca utilizar registros reais de alunos ou operacoes.
-- Cria fixture persistente e isolada para o roteiro Node de integracao.
-- O script NAO apaga dados. Guarde os UUIDs do SELECT final.
begin;
create temporary table if not exists magika_fixture_ids (
  turma_id uuid, aluno_id uuid, produto_renovacao_id uuid,
  curso_id uuid, produto_inicial_id uuid, matricula_id uuid, pagamento_id uuid
) on commit preserve rows;
truncate magika_fixture_ids;
do $fixture$
declare
  v_curso uuid := gen_random_uuid();
  v_turma uuid := gen_random_uuid();
  v_aluno uuid := gen_random_uuid();
  v_produto uuid := gen_random_uuid();
  v_renovacao uuid := gen_random_uuid();
  v_matricula uuid := gen_random_uuid();
  v_pagamento uuid := gen_random_uuid();
begin
  insert into public.alunos(id,nome,telefone)
  values(v_aluno,'TESTE INTEGRACAO ALUNO ' || left(v_aluno::text,8),'81999990001');
  insert into public.cursos(id,nome,formato)
  values(v_curso,'TESTE INTEGRACAO CURSO ' || left(v_curso::text,8),'turma');
  insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
  values(v_turma,v_curso,'TESTE INTEGRACAO TURMA ' || left(v_turma::text,8),
    current_date+1,current_date+31,'planejada',now()+interval '1 day','America/Recife');
  insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
  values(v_produto,v_curso,v_turma,'TESTE INTEGRACAO MATRICULA','matricula_turma',10,30);
  insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
  values(v_renovacao,v_curso,v_turma,'TESTE INTEGRACAO RENOVACAO','periodo_acesso',10,15);
  insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
  values(v_matricula,v_aluno,v_curso,v_turma,v_produto,'solicitada');
  insert into public.pagamentos(id,aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada)
  values(v_pagamento,v_aluno,v_produto,v_matricula,10,'aprovado','manual',30);
  if (select status from public.matriculas where id=v_matricula) <> 'ativa' then
    raise exception 'Pagamento nao ativou a matricula da fixture.';
  end if;
  insert into magika_fixture_ids
  values(v_turma,v_aluno,v_renovacao,v_curso,v_produto,v_matricula,v_pagamento);
end;
$fixture$;
commit;
select * from magika_fixture_ids;
