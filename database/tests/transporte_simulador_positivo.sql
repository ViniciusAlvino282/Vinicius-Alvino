begin;

create schema auditoria_transporte;
create table auditoria_transporte.contexto(dados jsonb not null);

do $$
declare
  admin uuid := gen_random_uuid();
  titular uuid := gen_random_uuid();
  rival uuid := gen_random_uuid();
  escopo uuid := gen_random_uuid();
  outro_escopo uuid := gen_random_uuid();
  worker uuid := gen_random_uuid();
  curso uuid;
  turma uuid;
  produto uuid;
  aluno uuid;
  matricula uuid;
  tabela record;
  reserva jsonb;
  operacoes jsonb := '[]';
  referencia text;
  conta constant text := '491760000000@s.whatsapp.net';
begin
  if current_database() !~ '^magika_adaptador_[a-f0-9]{8}$'
    or current_setting('magika.clone_transporte',true) is distinct from current_database()
    or exists(select 1 from integracao_privada.execucoes)
    or (select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated)<>15 then
    raise exception 'Clone de auditoria incompatível.';
  end if;
  for tabela in select conrelid::regclass as nome from pg_constraint where conname='integracao_bloqueada' loop
    execute format('alter table %s drop constraint integracao_bloqueada',tabela.nome);
  end loop;
  insert into auth.users(id) values (admin),(titular),(rival);
  insert into integracao_privada.identidades(usuario_id,papel)
    values (admin,'administrador'),(titular,'executor'),(rival,'executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por) values (escopo,'Auditoria transporte','ativa',admin);
  insert into integracao_privada.execucoes(id,nome,status,criada_por) values (outro_escopo,'Controle de escopo B','ativa',admin);
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values (escopo,titular,admin,clock_timestamp()+interval '1 hour'),
      (escopo,rival,admin,clock_timestamp()+interval '1 hour'),
      (outro_escopo,titular,admin,clock_timestamp()+interval '1 hour');

  for quantidade in 1..2 loop
    insert into public.cursos(nome,formato,execucao_integracao_id)
      values ('Curso sintético','turma',escopo) returning id into curso;
    insert into public.turmas(curso_id,nome,inicio_em,execucao_integracao_id)
      values (curso,'Turma sintética do transporte',now(),escopo) returning id into turma;
    insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
      values (curso,turma,'Fixture','matricula_turma',30,escopo) returning id into produto;
    for participante in 1..quantidade loop
      insert into public.alunos(nome,telefone,execucao_integracao_id)
        values ('Aluno sintético','+5581910000'||quantidade||participante,escopo) returning id into aluno;
      insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
        values (aluno,curso,turma,produto,'solicitada',escopo) returning id into matricula;
      insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
        values (aluno,matricula,produto,1,'aprovado',escopo);
    end loop;
    execute 'set local role magika_integracao';
    perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
    if quantidade=1 then
      select to_jsonb(r) into strict reserva
        from public.reservar_criacao_grupo_whatsapp_integracao(escopo,turma,worker) r;
      referencia := '7K4M9X2P8D6R3N5W';
    else
      reserva := public.reservar_criacao_grupo_whatsapp_multipla_integracao(escopo,turma,worker,240,2);
      referencia := '7K4M9X2P8D6R3N5Z';
    end if;
    if reserva->>'status' is distinct from 'reserva_adquirida'
      or public.preparar_correlacao_criacao_whatsapp_integracao(
        escopo,(reserva->>'operacao_id')::uuid,worker,(reserva->>'lease_token')::uuid,
        referencia,'Fixture [MG-'||referencia||']',conta,'INTEGRACAO') is distinct from 'preparado'
      or not public.marcar_inicio_criacao_grupo_whatsapp_integracao(
        escopo,(reserva->>'operacao_id')::uuid,worker,(reserva->>'lease_token')::uuid) then
      raise exception 'Reserva ou marcador da criação não confirmado.';
    end if;
    reset role;
    operacoes := operacoes || jsonb_build_array(reserva || jsonb_build_object('referencia',referencia));
  end loop;
  insert into auditoria_transporte.contexto values (jsonb_build_object(
    'execucao',escopo,'outroEscopo',outro_escopo,'administrador',admin,
    'titular',titular,'rival',rival,'worker',worker,'conta',conta,'criacao',operacoes
  ));
end
$$;
commit;
