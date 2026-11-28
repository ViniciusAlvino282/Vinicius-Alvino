begin;
do $$
declare
  contexto jsonb := (select dados from auditoria_transporte.contexto);
  administrador uuid := (contexto->>'administrador')::uuid;
  titular uuid := (contexto->>'titular')::uuid;
  escopo_indeterminado uuid := (contexto->>'execucao')::uuid;
  escopo uuid := gen_random_uuid();
  outro uuid := gen_random_uuid();
  recibo jsonb;
  recibo_outro jsonb;
  previa jsonb;
  operacional uuid;
begin
  insert into public.alunos(nome,telefone) values ('Controle operacional sintético','+558191009091')
    returning id into operacional;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
  perform public.criar_execucao_integracao(escopo,'Fixture ciclo A');
  perform public.criar_execucao_integracao(outro,'Fixture ciclo B');
  recibo := public.provisionar_fixture_integracao(escopo);
  recibo_outro := public.provisionar_fixture_integracao(outro);
  if recibo->>'status' is distinct from 'provisionada'
    or public.provisionar_fixture_integracao(escopo) is distinct from recibo then
    raise exception 'Provisionamento não foi idempotente.';
  end if;
  reset role;
  if not exists(select 1 from public.matriculas m join public.pagamentos p on p.matricula_id=m.id
    where m.id=(recibo->>'matricula_id')::uuid and m.status='ativa' and p.status='aprovado'
      and m.execucao_integracao_id=escopo and p.execucao_integracao_id=escopo) then
    raise exception 'Pagamento da fixture não percorreu o fluxo de negócio.';
  end if;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  begin
    perform public.provisionar_fixture_integracao(escopo);
    raise exception 'Executor provisionou fixture.';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.limpar_fixture_integracao(escopo);
    raise exception 'Executor executou limpeza.';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',administrador,'role','magika_integracao')::text,true);
  if not public.solicitar_encerramento_integracao(escopo) then
    raise exception 'Entrada permaneceu aberta.';
  end if;
  previa := public.limpar_fixture_integracao(escopo_indeterminado);
  if previa->'permitida' is distinct from 'false'::jsonb
    or (previa->'bloqueios'->>'mutacoes')::integer=0 then
    raise exception 'Limpeza ignorou as operações indeterminadas.';
  end if;
  previa := public.previsualizar_limpeza_integracao(escopo);
  if previa->'permitida' is distinct from 'true'::jsonb
    or previa->'registros'->>'pagamentos' is distinct from '1'
    or public.limpar_fixture_integracao(escopo)->>'status' is distinct from 'encerrada'
    or public.limpar_fixture_integracao(escopo)->>'status' is distinct from 'ja_encerrada' then
    raise exception 'Prévia, limpeza ou replay incompatível.';
  end if;
  reset role;
  if exists(select 1 from public.alunos where execucao_integracao_id=escopo)
    or not exists(select 1 from public.alunos where id=(recibo_outro->>'aluno_id')::uuid and execucao_integracao_id=outro)
    or not exists(select 1 from public.alunos where id=operacional and execucao_integracao_id is null) then
    raise exception 'Limpeza ultrapassou ou não concluiu seu escopo.';
  end if;
end
$$;
rollback;
