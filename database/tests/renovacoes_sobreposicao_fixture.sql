-- Dados sintéticos em PostgreSQL local isolado.
begin;
do $$
declare
  curso constant uuid := 'a9000000-0000-4000-8000-000000000001';
  turma constant uuid := 'a9000000-0000-4000-8000-000000000002';
  grupo constant uuid := 'a9000000-0000-4000-8000-000000000003';
  outro_grupo constant uuid := 'a9000000-0000-4000-8000-000000000004';
  aluno uuid;
  fim timestamptz;
begin
  insert into public.cursos(id,nome,formato) values(curso,'Fixture sobreposicao','turma');
  insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
  values(turma,curso,'Fixture de renovacoes',current_date-30,current_date+30,'ativa',now()-interval '30 days','America/New_York');
  insert into public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
  values(grupo,'Fixture grupo contratado','120363790900000001@g.us',true,true,true,'operacao_controlada'),
    (outro_grupo,'Fixture grupo alheio','120363790900000002@g.us',true,true,true,'operacao_controlada');
  insert into public.turmas_grupos_whatsapp(turma_id,grupo_whatsapp_id,ativo) values(turma,grupo,true);
  for d in 1..3 loop
    insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
    values(('a9000000-0000-4000-8000-'||lpad(d::text,11,'0')||'1')::uuid,curso,turma,'Renovacao '||d,'periodo_acesso',10,d);
  end loop;
  select d at time zone 'America/New_York' into strict fim
  from generate_series(((now() at time zone 'America/New_York')::date+1)::timestamp + interval '12 hours',
    ((now() at time zone 'America/New_York')::date+380)::timestamp + interval '12 hours',interval '1 day') d
  where ((d+interval '1 day') at time zone 'America/New_York') - (d at time zone 'America/New_York') <> interval '24 hours'
  order by d limit 1;
  for i in 1..7 loop
    aluno := ('a9100000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid;
    insert into public.alunos(id,nome,telefone) values(aluno,'Fixture aluno '||i,'+55819001230'||i);
    insert into public.periodos_acesso(id,aluno_id,grupo_id,inicio_em,termina_em,status)
    values(('a9200000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,aluno,grupo,now()-interval '20 days',fim,'ativo');
    insert into public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
    values(aluno,outro_grupo,now()-interval '20 days',fim+interval '30 days','ativo');
    insert into public.participacoes_grupo(aluno_id,grupo_id,status,entrou_em)
    values(aluno,grupo,'membro',now()-interval '10 days');
  end loop;
end $$;
commit;
