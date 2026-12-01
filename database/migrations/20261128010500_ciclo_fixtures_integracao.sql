begin;

create table integracao_privada.provisionamentos_fixture (
  execucao_id uuid primary key references integracao_privada.execucoes(id),
  administrador_id uuid not null references integracao_privada.identidades(usuario_id),
  recibo jsonb not null
);
alter table integracao_privada.provisionamentos_fixture enable row level security;
revoke all on integracao_privada.provisionamentos_fixture
  from public, anon, authenticated, service_role, magika_integracao, magika_simulador, magika_integracao_api;

create function public.provisionar_fixture_integracao(p_execucao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  situacao text;
  curso uuid;
  turma uuid;
  aluno uuid;
  produto uuid;
  matricula uuid;
  pagamento uuid;
  recibo jsonb;
begin
  select status into situacao from integracao_privada.execucoes
    where id=p_execucao_id and criada_por=ator for update;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  if situacao not in ('preparando','ativa') then return jsonb_build_object('status','encerramento'); end if;
  select p.recibo into recibo from integracao_privada.provisionamentos_fixture p where p.execucao_id=p_execucao_id;
  if found then return recibo; end if;
  if situacao<>'preparando' then return jsonb_build_object('status','provisionamento_indisponivel'); end if;

  insert into public.cursos(nome,formato,execucao_integracao_id)
    values ('Curso sintético de integração','turma',p_execucao_id) returning id into curso;
  insert into public.turmas(curso_id,nome,inicio_em,execucao_integracao_id)
    values (curso,'Fixture de integração',clock_timestamp(),p_execucao_id) returning id into turma;
  insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
    values (curso,turma,'Matrícula sintética','matricula_turma',30,p_execucao_id) returning id into produto;
  insert into public.alunos(nome,telefone,execucao_integracao_id)
    values ('Aluno sintético de integração','+558190001414',p_execucao_id) returning id into aluno;
  insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
    values (aluno,curso,turma,produto,'solicitada',p_execucao_id) returning id into matricula;
  insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
    values (aluno,matricula,produto,1,'aprovado',p_execucao_id) returning id into pagamento;
  recibo := jsonb_build_object('status','provisionada','execucao_id',p_execucao_id,'curso_id',curso,
    'turma_id',turma,'produto_id',produto,'aluno_id',aluno,'matricula_id',matricula,'pagamento_id',pagamento);
  insert into integracao_privada.provisionamentos_fixture values (p_execucao_id,ator,recibo);
  update integracao_privada.execucoes set status='ativa' where id=p_execucao_id;
  return recibo;
end;
$$;

create function public.previsualizar_limpeza_integracao(p_execucao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  situacao text;
  bloqueios jsonb;
begin
  select status into situacao from integracao_privada.execucoes
    where id=p_execucao_id and criada_por=ator for share;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  bloqueios := jsonb_build_object(
    'criacao', (select count(*) from public.operacoes_criacao_grupo_whatsapp
      where execucao_integracao_id=p_execucao_id and status in ('processando','grupo_criado','indeterminada')),
    'mutacoes', (select count(*) from public.operacoes_grupo_whatsapp
      where execucao_integracao_id=p_execucao_id and status in ('processando','indeterminada')),
    'notificacoes', (select count(*) from public.notificacoes
      where execucao_integracao_id=p_execucao_id and status in ('processando','resultado_indeterminado')));
  return jsonb_build_object('execucao_id',p_execucao_id,'status',situacao,'bloqueios',bloqueios,
    'permitida',situacao='encerrando' and bloqueios='{"criacao":0,"mutacoes":0,"notificacoes":0}'::jsonb,
    'registros',jsonb_build_object(
      'alunos',(select count(*) from public.alunos where execucao_integracao_id=p_execucao_id),
      'cursos',(select count(*) from public.cursos where execucao_integracao_id=p_execucao_id),
      'turmas',(select count(*) from public.turmas where execucao_integracao_id=p_execucao_id),
      'produtos',(select count(*) from public.produtos where execucao_integracao_id=p_execucao_id),
      'matriculas',(select count(*) from public.matriculas where execucao_integracao_id=p_execucao_id),
      'pagamentos',(select count(*) from public.pagamentos where execucao_integracao_id=p_execucao_id),
      'grupos',(select count(*) from public.grupos_whatsapp where execucao_integracao_id=p_execucao_id),
      'periodos',(select count(*) from public.periodos_acesso where execucao_integracao_id=p_execucao_id),
      'turma_encontros',(select count(*) from public.turma_encontros where execucao_integracao_id=p_execucao_id),
      'curso_materiais',(select count(*) from public.curso_materiais where execucao_integracao_id=p_execucao_id),
      'curso_midias',(select count(*) from public.curso_midias where execucao_integracao_id=p_execucao_id),
      'curso_aulas',(select count(*) from public.curso_aulas where execucao_integracao_id=p_execucao_id),
      'curso_modulos',(select count(*) from public.curso_modulos where execucao_integracao_id=p_execucao_id),
      'curso_categorias',(select count(*) from public.curso_categorias where execucao_integracao_id=p_execucao_id),
      'notificacoes',(select count(*) from public.notificacoes where execucao_integracao_id=p_execucao_id)));
end;
$$;

create function public.limpar_fixture_integracao(p_execucao_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ator uuid := integracao_privada.identidade('administrador');
  situacao text;
  previa jsonb;
begin
  select status into situacao from integracao_privada.execucoes
    where id=p_execucao_id and criada_por=ator for update;
  if not found then raise exception using errcode='42501',message='Execução indisponível.'; end if;
  if situacao='encerrada' then return jsonb_build_object('status','ja_encerrada'); end if;
  previa := public.previsualizar_limpeza_integracao(p_execucao_id);
  if previa->'permitida' is distinct from 'true'::jsonb then return previa; end if;

  delete from integracao_privada.observacoes_simuladas o using integracao_privada.efeitos_mudanca_simulada e
    where e.id=o.efeito_id and e.execucao_id=p_execucao_id;
  delete from integracao_privada.efeitos_mudanca_simulada where execucao_id=p_execucao_id;
  delete from integracao_privada.observacoes_criacao_simulada o using integracao_privada.efeitos_criacao_simulada e
    where e.id=o.grupo_evento_id and e.execucao_id=p_execucao_id;
  delete from integracao_privada.participantes_simulados p using integracao_privada.efeitos_criacao_simulada e
    where e.id=p.evento_id and e.execucao_id=p_execucao_id;
  delete from integracao_privada.grupos_simulados g using integracao_privada.efeitos_criacao_simulada e
    where e.id=g.evento_id and e.execucao_id=p_execucao_id;
  delete from integracao_privada.efeitos_criacao_simulada where execucao_id=p_execucao_id;
  delete from public.investigacoes_criacao_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.participantes_criacao_grupo_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.operacoes_criacao_grupo_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.operacoes_grupo_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.notificacoes where execucao_integracao_id=p_execucao_id;
  delete from public.periodos_acesso where execucao_integracao_id=p_execucao_id;
  delete from public.participacoes_grupo where execucao_integracao_id=p_execucao_id;
  delete from public.pagamentos where execucao_integracao_id=p_execucao_id;
  delete from public.matriculas where execucao_integracao_id=p_execucao_id;
  delete from public.turmas_grupos_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.grupos_whatsapp where execucao_integracao_id=p_execucao_id;
  delete from public.produtos where execucao_integracao_id=p_execucao_id;
  delete from public.alunos where execucao_integracao_id=p_execucao_id;
  delete from public.turma_encontros where execucao_integracao_id=p_execucao_id;
  delete from public.curso_materiais where execucao_integracao_id=p_execucao_id;
  delete from public.curso_midias where execucao_integracao_id=p_execucao_id;
  delete from public.curso_aulas where execucao_integracao_id=p_execucao_id;
  delete from public.curso_modulos where execucao_integracao_id=p_execucao_id;
  delete from public.turmas where execucao_integracao_id=p_execucao_id;
  delete from public.cursos where execucao_integracao_id=p_execucao_id;
  delete from public.curso_categorias where execucao_integracao_id=p_execucao_id;
  update integracao_privada.autorizacoes set revogada_em=clock_timestamp(),revogada_por=ator,
    motivo_revogacao='encerramento' where execucao_id=p_execucao_id and revogada_em is null;
  update integracao_privada.execucoes set status='encerrada' where id=p_execucao_id;
  return jsonb_build_object('status','encerrada','inventario',previa);
end;
$$;

revoke all on function public.provisionar_fixture_integracao(uuid),public.previsualizar_limpeza_integracao(uuid),
  public.limpar_fixture_integracao(uuid) from public, anon, authenticated, service_role, magika_simulador, magika_integracao_api;
grant execute on function public.provisionar_fixture_integracao(uuid),public.previsualizar_limpeza_integracao(uuid),
  public.limpar_fixture_integracao(uuid) to magika_integracao;

commit;
