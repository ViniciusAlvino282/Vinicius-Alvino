begin;

do $$
declare
  admin uuid := gen_random_uuid();
  titular uuid := gen_random_uuid();
  rival uuid := gen_random_uuid();
  executor_b uuid := gen_random_uuid();
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  worker uuid := gen_random_uuid();
  escopo uuid;
  grupo uuid;
  aluno uuid;
  operacao uuid;
  operacoes uuid[] := array[]::uuid[];
  credencial_a uuid;
  credencial_b uuid;
  operacao_falha uuid;
  credencial_falha uuid;
  inclusao_fixture uuid;
  pagamento_fixture uuid;
  objeto text;
  pn constant text := '558191000001@s.whatsapp.net';
  ausencia constant jsonb := '{"membro_ausente_confirmado":true}';
begin
  foreach objeto in array array['alunos','grupos_whatsapp','participacoes_grupo','operacoes_grupo_whatsapp','pagamentos'] loop
    execute format('alter table public.%I drop constraint integracao_bloqueada',objeto);
  end loop;

  insert into auth.users(id) values (admin),(titular),(rival),(executor_b);
  insert into integracao_privada.identidades(usuario_id,papel)
    values (admin,'administrador'),(titular,'executor'),(rival,'executor'),(executor_b,'executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por)
    values (a,'A','ativa',admin),(b,'B','ativa',admin);
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values (a,titular,admin,now()+interval '1 hour'),(a,rival,admin,now()+interval '1 hour'),
           (b,executor_b,admin,now()+interval '1 hour');

  foreach escopo in array array[a,b,null::uuid] loop
    insert into public.alunos(nome,telefone,execucao_integracao_id)
      values ('Fixture', '+558191000001',escopo) returning id into aluno;
    insert into public.grupos_whatsapp(nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao,execucao_integracao_id)
      values ('Fixture',case when escopo is null then '12036300000880'||cardinality(operacoes)||'@g.us'
        else 'mg-int-' || gen_random_uuid()::text || '@g.us' end,true,true,true,'operacao_controlada',escopo)
      returning id into grupo;
    insert into public.participacoes_grupo(aluno_id,grupo_id,status,execucao_integracao_id)
      values (aluno,grupo,'remocao_pendente',escopo);
    insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,execucao_integracao_id)
      values (aluno,grupo,'remover','pendente',escopo) returning id into operacao;
    operacoes := array_append(operacoes,operacao);
  end loop;

  execute 'set local role service_role';
  begin
    perform public.reivindicar_remocao_especifica_grupo_whatsapp(worker,operacoes[1]);
    raise exception 'Assinatura operacional aceitou fixture';
  exception when raise_exception then
    if sqlerrm not like 'Opera%o de remo%o n%o encontrada.' then raise; end if;
  end;
  if (select count(*) from public.reivindicar_remocoes_grupo_whatsapp(worker)
    where operacao_id = operacoes[3]) <> 1 then
    raise exception 'Consumidor operacional deixou de reivindicar o controle';
  end if;

  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  begin
    perform public.reivindicar_remocao_integracao(a,worker,operacoes[2]);
    raise exception 'A reivindicou B';
  exception when raise_exception then
    if sqlerrm not like 'Opera%o de remo%o n%o encontrada.' then raise; end if;
  end;
  begin
    perform public.reivindicar_remocao_integracao(a,worker,operacoes[3]);
    raise exception 'A reivindicou produção';
  exception when raise_exception then
    if sqlerrm not like 'Opera%o de remo%o n%o encontrada.' then raise; end if;
  end;
  select lease_token into strict credencial_a from public.reivindicar_remocao_integracao(a,worker,operacoes[1]);
  if not public.transicionar_remocao_integracao(a,operacoes[1],worker,credencial_a,'autorizar',pn)
    or not public.transicionar_remocao_integracao(a,operacoes[1],worker,credencial_a,'iniciar',pn) then
    raise exception 'Titular não conseguiu preparar e iniciar remoção';
  end if;
  begin
    perform public.finalizar_remocao_integracao(a,operacoes[1],worker,credencial_a,'falha','Fixture','{}',0);
    raise exception 'Remoção já iniciada voltou à fila';
  exception when raise_exception then
    if sqlerrm <> 'Mutacao iniciada exige confirmacao ou reconciliacao.' then raise; end if;
  end;
  if not public.finalizar_remocao_integracao(a,operacoes[1],worker,credencial_a,'indeterminada','Fixture','{}') then
    raise exception 'Remoção iniciada não foi preservada como indeterminada';
  end if;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',rival,'role','magika_integracao')::text,true);
  if public.transicionar_remocao_integracao(a,operacoes[1],worker,credencial_a,'retorno') then
    raise exception 'Executor rival utilizou o lease alheio';
  end if;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_b,'role','magika_integracao')::text,true);
  select lease_token into strict credencial_b from public.reivindicar_remocao_integracao(b,worker,operacoes[2]);
  if public.transicionar_remocao_integracao(b,operacoes[2],worker,credencial_a,'autorizar',pn) then
    raise exception 'B aceitou lease de A';
  end if;
  if not public.transicionar_remocao_integracao(b,operacoes[2],worker,credencial_b,'autorizar',pn)
    or not public.transicionar_remocao_integracao(b,operacoes[2],worker,credencial_b,'iniciar',pn)
    or not public.transicionar_remocao_integracao(b,operacoes[2],worker,credencial_b,'retorno')
    or not public.confirmar_remocao_integracao(b,operacoes[2],worker,credencial_b,'fixture',ausencia)
    or not public.confirmar_remocao_integracao(b,operacoes[2],worker,credencial_b,'fixture',ausencia) then
    raise exception 'Confirmação ou replay de remoção de B falhou';
  end if;
  begin
    perform public.confirmar_remocao_integracao(b,operacoes[2],worker,credencial_b,'outro',ausencia);
    raise exception 'Replay aceitou recibo diferente';
  exception when insufficient_privilege then null;
  end;
  reset role;
  update public.participacoes_grupo p set status='remocao_pendente'
  from public.operacoes_grupo_whatsapp o
  where o.id=operacoes[2] and p.aluno_id=o.aluno_id and p.grupo_id=o.grupo_id;
  insert into public.operacoes_grupo_whatsapp(aluno_id,grupo_id,acao,status,execucao_integracao_id)
    select aluno_id,grupo_id,'remover','pendente',b from public.operacoes_grupo_whatsapp where id=operacoes[2]
    returning id into operacao_falha;
  execute 'set local role magika_integracao';
  select lease_token into strict credencial_falha
    from public.reivindicar_remocao_integracao(b,worker,operacao_falha);
  if not public.finalizar_remocao_integracao(b,operacao_falha,worker,credencial_falha,'falha','Fixture','{}',60) then
    raise exception 'Falha autenticada pré-marcador não foi registrada';
  end if;

  execute 'set local role service_role';
  if public.transicionar_mutacao_whatsapp(operacoes[1],worker,credencial_a,'retorno') then
    raise exception 'Transição operacional aceitou lease de A';
  end if;
  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin,'role','magika_integracao')::text,true);
  perform public.revogar_executor_integracao(a,titular,'fixture');
  perform public.solicitar_encerramento_integracao(b);

  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  if not public.transicionar_remocao_integracao(a,operacoes[1],worker,credencial_a,'retorno') then
    raise exception 'Retorno do marcador original foi perdido após revogação';
  end if;
  begin
    perform public.transicionar_remocao_integracao(a,operacoes[1],worker,credencial_a,'iniciar',pn);
    raise exception 'Revogação não bloqueou novo marcador';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',executor_b,'role','magika_integracao')::text,true);
  begin
    perform public.transicionar_remocao_integracao(b,operacoes[2],worker,credencial_b,'autorizar',pn);
    raise exception 'Encerramento não bloqueou nova autorização';
  exception when insufficient_privilege then null;
  end;
  reset role;
  if (select status from public.operacoes_grupo_whatsapp where id=operacao_falha) is distinct from 'falha' then
    raise exception 'Falha não preservou a operação de B';
  end if;
  insert into public.pagamentos(aluno_id,grupo_id,valor,execucao_integracao_id)
    select aluno_id,grupo_id,1,a from public.operacoes_grupo_whatsapp where id=operacoes[1]
    returning id into pagamento_fixture;
  insert into public.operacoes_grupo_whatsapp(
    aluno_id,grupo_id,acao,status,execucao_integracao_id,worker_id,lease_token,lease_expires_at,
    tipo_concessao,pagamento_id
  )
    select aluno_id,grupo_id,'adicionar','processando',a,worker,gen_random_uuid(),now()-interval '1 minute',
      'renovacao',pagamento_fixture
    from public.operacoes_grupo_whatsapp where id=operacoes[1]
    returning id into inclusao_fixture;
  execute 'set local role service_role';
  begin
    perform public.reivindicar_inclusao_especifica_grupo_whatsapp(worker,inclusao_fixture);
    raise exception 'Inclusão operacional aceitou fixture';
  exception when raise_exception then
    if sqlerrm not like '%n%o encontrada%' then raise; end if;
  end;
  perform public.reivindicar_operacoes_grupo_whatsapp(worker);
  reset role;
  if (select executor_integracao_lease_id from public.operacoes_grupo_whatsapp where id=operacoes[1]) is distinct from titular
    or (select executor_integracao_lease_id from public.operacoes_grupo_whatsapp where id=operacoes[2]) is distinct from executor_b
    or has_function_privilege('magika_integracao','integracao_privada.reivindicar_remocao_especifica(uuid,uuid,integer,uuid,uuid)','EXECUTE')
    or has_function_privilege('authenticated','public.reivindicar_remocao_integracao(uuid,uuid,uuid,integer)','EXECUTE') then
    raise exception 'Identidade persistida ou ACL incompatível';
  end if;
  if (select jsonb_array_length(resultado->'confirmacoes') from public.operacoes_grupo_whatsapp
    where id=operacoes[2]) is distinct from 1 then
    raise exception 'Replay acrescentou outro recibo';
  end if;
  if (select status from public.operacoes_grupo_whatsapp where id=inclusao_fixture) <> 'processando' then
    raise exception 'Recuperação legada alterou lease de inclusão da fixture';
  end if;
  raise notice 'Remoção: escopos A/B/produção, leases, revogação e retorno original comprovados.';
end;
$$;

rollback;
