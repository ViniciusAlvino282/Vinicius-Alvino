begin;
do $$
declare
  curso uuid := gen_random_uuid();
  turma uuid := gen_random_uuid();
  produto uuid := gen_random_uuid();
  worker uuid := gen_random_uuid();
  jid text := '120363000000807007@g.us';
  aluno uuid;
  matricula uuid;
  reserva jsonb;
  criacao uuid;
  lease uuid;
  prova jsonb;
  grupo uuid;
begin
  if current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' then
    raise exception 'Ensaio exige catálogo descartável.';
  end if;
  insert into public.cursos(id,nome,formato) values(curso,'Curso lote sintético','turma');
  insert into public.turmas(id,curso_id,nome,data_inicio,data_fim,status,inicio_em,fuso_horario)
    values(turma,curso,'Turma lote sintético',current_date-1,current_date+29,'ativa',now()-interval '1 day','America/Recife');
  insert into public.produtos(id,curso_id,turma_id,nome,tipo,preco,duracao_dias)
    values(produto,curso,turma,'Produto lote sintético','matricula_turma',10,30);

  reserva := public.reservar_criacao_grupo_whatsapp_multipla(turma,worker,240,20);
  if reserva->>'status' is distinct from 'aguardando_aluno' then
    raise exception 'Reserva sem elegíveis: %', reserva;
  end if;

  for i in 1..23 loop
    aluno := gen_random_uuid();
    matricula := gen_random_uuid();
    insert into public.alunos(id,nome,telefone)
      values(aluno,'Aluno lote ' || i,'+558170100' || lpad(i::text,4,'0'));
    insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
      values(matricula,aluno,curso,turma,produto,'solicitada');
    insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
      values(aluno,produto,matricula,10,'aprovado','manual',30,now()-make_interval(mins=>24-i));
  end loop;

  reserva := public.reservar_criacao_grupo_whatsapp_multipla(turma,worker,240,20);
  criacao := (reserva->>'operacao_id')::uuid;
  lease := (reserva->>'lease_token')::uuid;
  if jsonb_array_length(reserva->'participantes') is distinct from 20
     or public.marcar_inicio_criacao_grupo_whatsapp(criacao,worker,lease) is distinct from true
     or public.registrar_grupo_criado_whatsapp(criacao,worker,lease,jid) is distinct from true then
    raise exception 'Falha na reserva ou no registro do lote de vinte.';
  end if;

  select jsonb_build_object('grupo_jid',jid,'addressing_mode','pn',
    'bot',jsonb_build_object('jid','5581999999999@s.whatsapp.net','papel','admin'),
    'participantes',jsonb_agg(jsonb_build_object('aluno_id',p.aluno_id,'identificador',p.jid_planejado,
      'lista_comparavel',true,'status',case when p.ordem = 20 then 'ausente' else 'presente' end) order by p.ordem))
  into prova from public.participantes_criacao_grupo_whatsapp p where p.operacao_criacao_id=criacao;
  for i in 1..2 loop
    if public.confirmar_criacao_grupo_whatsapp_multipla(criacao,worker,lease,prova) is distinct from 'confirmado' then
      raise exception 'Confirmação do lote falhou na chamada %.',i;
    end if;
  end loop;

  select grupo_whatsapp_id into strict grupo from public.turmas_grupos_whatsapp where turma_id=turma and ativo;
  if (select count(*) from public.periodos_acesso p where p.grupo_id=grupo) <> 19
     or (select count(*) from public.operacoes_grupo_whatsapp o where o.grupo_id=grupo
         and o.acao='adicionar' and o.status='pendente') <> 4 then
    raise exception 'Confirmação perdeu uma inclusão ou duplicou uma concessão.';
  end if;
  update public.operacoes_grupo_whatsapp o set status='falha',
    resultado='{"diagnostico_erro":{"categoria":"capacidade_grupo_whatsapp"}}'
  where o.grupo_id=grupo and o.status='pendente';

  aluno := gen_random_uuid();
  matricula := gen_random_uuid();
  insert into public.alunos(id,nome,telefone) values(aluno,'Matrícula após criação','+5581701000024');
  insert into public.matriculas(id,aluno_id,curso_id,turma_id,produto_id,status)
    values(matricula,aluno,curso,turma,produto,'ativa');
  insert into public.pagamentos(aluno_id,produto_id,matricula_id,valor,status,provedor,duracao_dias_contratada,pago_em)
    values(aluno,produto,matricula,10,'aprovado','manual',30,now());
  if not exists (select 1 from public.operacoes_grupo_whatsapp o
      where o.grupo_id=grupo and o.aluno_id=aluno and o.acao='adicionar' and o.status='pendente')
     or public.reservar_criacao_grupo_whatsapp_multipla(turma,worker,240,20)->>'status' is distinct from 'grupo_existente' then
    raise exception 'Matricula nova deve entrar na fila do único grupo da turma.';
  end if;
  update public.turmas_grupos_whatsapp set ativo=false where turma_id=turma;
  begin
    reserva := public.reservar_criacao_grupo_whatsapp_multipla(turma,worker,240,20);
    if reserva->>'status' = 'reserva_adquirida' then
      raise exception 'Grupo desativado abriu indevidamente uma nova criação.';
    end if;
  exception when check_violation then
    if sqlerrm <> 'Turma já possui histórico de grupo WhatsApp.' then raise; end if;
  end;
end $$;

insert into auth.users(id) values
 ('a1530010-0000-4000-8000-000000000001'),('a1530010-0000-4000-8000-000000000002');
insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo) values
 ('a1530010-0000-4000-8000-000000000001','administrador',true),
 ('a1530010-0000-4000-8000-000000000002','operador',true);
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"a1530010-0000-4000-8000-000000000001","role":"authenticated"}',true);
do $$
begin
  if jsonb_array_length(public.crm_listar_impedimentos_capacidade_whatsapp()) <> 4 then
    raise exception 'Ocorrências de capacidade não chegaram ao administrador.';
  end if;
end $$;
select set_config('request.jwt.claims','{"sub":"a1530010-0000-4000-8000-000000000002","role":"authenticated"}',true);
do $$
begin
  perform public.crm_listar_impedimentos_capacidade_whatsapp();
  raise exception 'Operador obteve ocorrências administrativas.';
exception when insufficient_privilege then null;
end $$;
rollback;
