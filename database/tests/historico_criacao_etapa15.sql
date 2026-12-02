DO $fixture$
DECLARE
  curso uuid;
  turma uuid;
  aluno uuid;
  produto uuid;
  matricula uuid;
  pagamento uuid;
BEGIN
  INSERT INTO public.cursos(nome,formato) VALUES ('Fixture historico H1','turma') RETURNING id INTO curso;
  INSERT INTO public.turmas(curso_id,nome,status,inicio_em,data_inicio)
    VALUES (curso,'Fixture historico H1','ativa',now()-interval '1 day',current_date-1) RETURNING id INTO turma;
  INSERT INTO public.alunos(nome,telefone)
    VALUES ('Fixture historico H1','+5581999900919') RETURNING id INTO aluno;
  INSERT INTO public.produtos(curso_id,turma_id,nome,tipo,duracao_dias)
    VALUES (curso,turma,'Fixture historico H1','matricula_turma',30) RETURNING id INTO produto;
  INSERT INTO public.matriculas(aluno_id,curso_id,turma_id,produto_id,status)
    VALUES (aluno,curso,turma,produto,'solicitada') RETURNING id INTO matricula;
  INSERT INTO public.pagamentos(aluno_id,matricula_id,produto_id,valor,status)
    VALUES (aluno,matricula,produto,1,'aprovado') RETURNING id INTO pagamento;

  INSERT INTO public.operacoes_criacao_grupo_whatsapp(
    turma_id,nome_grupo,primeiro_aluno_id,primeira_matricula_id,primeiro_pagamento_id,
    status,tentativas,chamada_externa_iniciada_em,resultado
  )
  SELECT turma,'H1 historico '||f.caso,aluno,matricula,pagamento,'falha',f.reservas,
    CASE WHEN f.inicio THEN now() END,f.resultado
  FROM (VALUES
    ('reserva',5,false,'{}'::jsonb),
    ('inicio',5,true,'{}'),
    ('ausencia',1,false,'{"reconciliacao":{"consulta_conclusiva":true,"grupo_encontrado":false}}'),
    ('inicio e recibo',1,true,'{"reconciliacao":{"consulta_conclusiva":true,"grupo_encontrado":false}}'),
    ('recibo excepcional',1,false,'{"reconciliacao":{"consulta_conclusiva":false}}')
  ) f(caso,reservas,inicio,resultado);
END $fixture$;
