begin;

do $$
declare
  admin uuid := gen_random_uuid();
  titular uuid := gen_random_uuid();
  rival uuid := gen_random_uuid();
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  worker uuid := gen_random_uuid();
  escopo uuid;
  curso uuid;
  turma uuid;
  produto uuid;
  aluno uuid;
  matricula uuid;
  turmas uuid[] := array[]::uuid[];
  objeto text;
  reserva jsonb;
  operacao uuid;
  credencial uuid;
  operacao_b uuid;
  credencial_b uuid;
  jid_b text;
  jid_a text;
  grupo_b uuid;
  evidencia jsonb;
  efeito record;
  efeito_delegado jsonb;
  metadados jsonb;
  mudanca uuid;
  credencial_mudanca uuid;
  evento_mudanca jsonb;
  op_recuperacao uuid;
  lease_recuperacao uuid;
  efeito_admin record;
  op_admin uuid;
  lease_admin uuid;
  ref_recuperacao constant text := '7K4M9X2P8D6R3N5Z';
  referencia constant text := '7K4M9X2P8D6R3N5W';
  nome_correlacao constant text := 'Fixture [MG-7K4M9X2P8D6R3N5W]';
  conta constant text := '491760000000@s.whatsapp.net';
  resultado record;
begin
  foreach objeto in array array[
    'alunos','cursos','turmas','produtos','matriculas','pagamentos',
    'operacoes_criacao_grupo_whatsapp','participantes_criacao_grupo_whatsapp','grupos_whatsapp',
    'turmas_grupos_whatsapp','participacoes_grupo','operacoes_grupo_whatsapp','periodos_acesso',
    'investigacoes_criacao_whatsapp'
  ] loop
    execute format('alter table public.%I drop constraint integracao_bloqueada',objeto);
  end loop;
  insert into auth.users(id) values (admin),(titular),(rival);
  insert into integracao_privada.identidades(usuario_id,papel)
    values (admin,'administrador'),(titular,'executor'),(rival,'executor');
  insert into integracao_privada.execucoes(id,nome,status,criada_por)
    values (a,'A','ativa',admin),(b,'B','ativa',admin);
  insert into integracao_privada.autorizacoes(execucao_id,usuario_id,autorizada_por,valida_ate)
    values (a,titular,admin,now()+interval '1 hour'),(a,rival,admin,now()+interval '1 hour'),
           (b,rival,admin,now()+interval '1 hour');

  foreach escopo in array array[a,b,null::uuid,a,a] loop
    insert into public.cursos(nome,formato,execucao_integracao_id)
      values ('Curso sintético','turma',escopo) returning id into curso;
    insert into public.turmas(curso_id,nome,inicio_em,execucao_integracao_id)
      values (curso,'Turma sintética',now(),escopo) returning id into turma;
    turmas := array_append(turmas,turma);
    insert into public.produtos(curso_id,turma_id,nome,tipo,duracao_dias,execucao_integracao_id)
      values (curso,turma,'Fixture','matricula_turma',30,escopo) returning id into produto;
    for i in 1..2 loop
      insert into public.alunos(nome,telefone,execucao_integracao_id)
        values ('Aluno sintético','+55819100000'||i,escopo) returning id into aluno;
      insert into public.matriculas(aluno_id,curso_id,turma_id,produto_id,status,execucao_integracao_id)
        values (aluno,curso,turma,produto,'solicitada',escopo) returning id into matricula;
      insert into public.pagamentos(aluno_id,matricula_id,produto_id,valor,status,execucao_integracao_id)
        values (aluno,matricula,produto,1,'aprovado',escopo);
    end loop;
  end loop;

  execute 'set local role service_role';
  begin
    perform public.reservar_criacao_grupo_whatsapp_multipla(turmas[1],worker,240,2);
    raise exception 'Produção aceitou turma de integração';
  exception when raise_exception then
    if sqlerrm <> 'Turma nao encontrada.' then raise; end if;
  end;
  select * into strict resultado from public.reservar_criacao_grupo_whatsapp(turmas[3],worker);
  if resultado.status <> 'reserva_adquirida' then raise exception 'Controle operacional não reservado'; end if;

  execute 'set local role magika_integracao';
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  begin
    perform public.reservar_criacao_grupo_whatsapp_integracao(a,turmas[2],worker);
    raise exception 'A aceitou turma de B';
  exception when raise_exception then
    if sqlerrm <> 'Turma nao encontrada.' then raise; end if;
  end;
  reserva := public.reservar_criacao_grupo_whatsapp_multipla_integracao(a,turmas[1],worker,240,2);
  if reserva->>'status' is distinct from 'reserva_adquirida'
    or jsonb_array_length(reserva->'participantes') is distinct from 2 then
    raise exception 'Reserva múltipla não selecionou os participantes de A';
  end if;
  operacao := (reserva->>'operacao_id')::uuid;
  credencial := (reserva->>'lease_token')::uuid;
  perform public.validar_primeiro_aluno_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial);
  if public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial)
    or public.preparar_correlacao_criacao_whatsapp_integracao(
      a,operacao,worker,credencial,referencia,nome_correlacao,conta,'PRODUCAO') <> 'bloqueado'
    or public.preparar_correlacao_criacao_whatsapp_integracao(
      a,operacao,worker,credencial,referencia,nome_correlacao,conta,'INTEGRACAO') <> 'preparado' then
    raise exception 'Correlação não protegeu o ambiente ou o marcador';
  end if;

  perform set_config('request.jwt.claims',jsonb_build_object('sub',rival,'role','magika_integracao')::text,true);
  select * into strict resultado from public.reservar_criacao_grupo_whatsapp_integracao(a,turmas[1],worker);
  if resultado.operacao_id is distinct from operacao or resultado.lease_token is not null then
    raise exception 'Reserva individual concorrente expôs ou substituiu a credencial';
  end if;
  if public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial) then
    raise exception 'Lease de criação aceito para outro executor';
  end if;
  begin
    perform public.validar_primeiro_aluno_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial);
    raise exception 'Outro executor utilizou o lease';
  exception when raise_exception then
    if sqlerrm <> 'Reserva de criacao invalida, expirada ou ja iniciada.' then raise; end if;
  end;
  select * into strict resultado from public.reservar_criacao_grupo_whatsapp_integracao(b,turmas[2],worker);
  if resultado.status <> 'reserva_adquirida' then raise exception 'B não reservou sua turma'; end if;
  operacao_b := resultado.operacao_id;
  credencial_b := resultado.lease_token;
  reset role;
  update public.operacoes_criacao_grupo_whatsapp set lease_expires_at=clock_timestamp()+interval '10 milliseconds'
  where id=operacao_b;
  perform pg_sleep(0.02);
  execute 'set local role magika_integracao';
  if public.marcar_falha_criacao_grupo_whatsapp_integracao(b,operacao_b,worker,credencial_b,'Fixture') then
    raise exception 'Transação antiga reaproveitou lease de criação já expirado';
  end if;
  select * into strict resultado from public.reservar_criacao_grupo_whatsapp_integracao(b,turmas[2],worker);
  if resultado.status <> 'reserva_adquirida' then raise exception 'B não recuperou lease expirado'; end if;
  operacao_b := resultado.operacao_id;
  credencial_b := resultado.lease_token;
  jid_b := 'mg-int-' || operacao_b::text || '@g.us';
  if public.preparar_correlacao_criacao_whatsapp_integracao(
      b,operacao_b,worker,credencial_b,'7K4M9X2P8D6R3N5Y','Fixture [MG-7K4M9X2P8D6R3N5Y]',conta,'INTEGRACAO') <> 'preparado'
    or not public.marcar_inicio_criacao_grupo_whatsapp_integracao(b,operacao_b,worker,credencial_b)
    or public.registrar_grupo_criado_integracao(b,operacao_b,worker,credencial_b,jid_b,referencia,conta) then
    raise exception 'Registro do JID não validou correlação e marcador';
  end if;
  begin
    perform public.registrar_grupo_criado_integracao(b,operacao_b,worker,credencial_b,jid_b,'7K4M9X2P8D6R3N5Y',conta);
    raise exception 'Executor fabricou efeito apenas por conhecer o JID esperado';
  exception when insufficient_privilege then null;
  end;
  reset role;
  execute 'set local role magika_simulador';
  perform integracao_privada.executar_criacao_simulada(b,operacao_b);
  if integracao_privada.consultar_grupo_simulado(a,jid_b) is not null then
    raise exception 'Consulta do simulador atravessou escopos';
  end if;
  execute 'set local role magika_integracao';
  if not public.registrar_grupo_criado_integracao(b,operacao_b,worker,credencial_b,jid_b,'7K4M9X2P8D6R3N5Y',conta) then
    raise exception 'Efeito legítimo de B não permitiu o registro';
  end if;
  evidencia := jsonb_build_object(
    'execucao_id',b,'operacao_id',operacao_b,'referencia','7K4M9X2P8D6R3N5Y',
    'consulta_conclusiva',true,'participante_inicial_confirmado',true,
    'grupo_jid',jid_b,'aluno_id',resultado.primeiro_aluno_id,
    'participante_jid_planejado',substring(resultado.telefone from 2)||'@s.whatsapp.net',
    'addressing_mode','pn','bot',jsonb_build_object('jid',conta,'papel','admin'));
  grupo_b := public.confirmar_criacao_individual_integracao(b,operacao_b,worker,credencial_b,evidencia);
  if grupo_b is null or public.confirmar_criacao_individual_integracao(b,operacao_b,worker,credencial_b,evidencia)
    is distinct from grupo_b then raise exception 'Replay individual não retornou o grupo original'; end if;
  begin
    perform public.confirmar_criacao_individual_integracao(b,operacao_b,worker,credencial_b,evidencia||'{"outro":true}');
    raise exception 'Replay individual aceitou recibo divergente';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  if not public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial)
    or public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,operacao,worker,credencial) then
    raise exception 'Marcador não foi exclusivo ao titular e a uma única execução';
  end if;
  jid_a := 'mg-int-' || operacao::text || '@g.us';
  reset role;
  execute 'set local role magika_simulador';
  perform integracao_privada.executar_criacao_simulada(a,operacao);
  metadados := integracao_privada.consultar_grupo_simulado(a,jid_a);
  if jsonb_array_length(metadados->'participants') is distinct from 3
    or not exists (select 1 from jsonb_array_elements(metadados->'participants') p
      where p->>'phoneNumber'=conta and p->>'admin'='admin') then
    raise exception 'Grupo simulado não persistiu participantes e administrador';
  end if;
  execute 'set local role magika_integracao';
  if not public.registrar_grupo_criado_integracao(a,operacao,worker,credencial,jid_a,referencia,conta) then
    raise exception 'Registro do JID múltiplo falhou';
  end if;
  select jsonb_agg(jsonb_build_object('aluno_id',p.item->>'aluno_id','identificador',p.item->>'jid',
    'status',case when p.ordem=1 then 'presente' else 'ausente' end,'lista_comparavel',true))
    into evidencia
  from jsonb_array_elements(reserva->'participantes') with ordinality as p(item,ordem);
  evidencia := jsonb_build_object('execucao_id',a,'operacao_id',operacao,'referencia',referencia,
    'grupo_jid',jid_a,'addressing_mode','pn','bot',jsonb_build_object('jid',conta,'papel','admin'),
    'participantes',evidencia);
  if public.confirmar_criacao_multipla_integracao(a,operacao,worker,credencial,evidencia) <> 'confirmado'
    or public.confirmar_criacao_multipla_integracao(a,operacao,worker,credencial,evidencia) <> 'confirmado' then
    raise exception 'Confirmação múltipla com presença parcial ou replay falhou';
  end if;
  reset role;
  select id into strict mudanca from public.operacoes_grupo_whatsapp where execucao_integracao_id=a and status='pendente';
  execute 'set local role magika_integracao';
  select lease_token into strict credencial_mudanca from public.reivindicar_inclusao_integracao(a,worker,mudanca);
  select p.item->>'jid' into strict jid_b from jsonb_array_elements(reserva->'participantes') with ordinality p(item,ordem)
    where p.ordem=2;
  if not public.transicionar_inclusao_integracao(a,mudanca,worker,credencial_mudanca,'autorizar',jid_b)
    or not public.transicionar_inclusao_integracao(a,mudanca,worker,credencial_mudanca,'iniciar',jid_b) then
    raise exception 'Marcador da mudança simulada indisponível';
  end if;
  execute 'set local role magika_simulador';
  evento_mudanca := integracao_privada.executar_mudanca_simulada(a,mudanca,'adicionar');
  if evento_mudanca->>'eventoId' is null
    or integracao_privada.executar_mudanca_simulada(a,mudanca,'adicionar') is distinct from evento_mudanca
    or integracao_privada.observar_mudanca_simulada(a,mudanca)->>'presenca' is distinct from 'presente'
    or integracao_privada.observar_mudanca_simulada(b,mudanca)->>'presenca' is distinct from 'inconclusivo' then
    raise exception 'Efeito ou observação da inclusão não respeitou replay e escopo';
  end if;
  execute 'set local role magika_integracao';

  select * into strict resultado from public.reservar_criacao_grupo_whatsapp_integracao(a,turmas[4],worker);
  op_recuperacao := resultado.operacao_id;
  lease_recuperacao := resultado.lease_token;
  if public.preparar_correlacao_criacao_whatsapp_integracao(a,op_recuperacao,worker,lease_recuperacao,
      ref_recuperacao,'Fixture [MG-7K4M9X2P8D6R3N5Z]',conta,'INTEGRACAO') <> 'preparado'
    or not public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op_recuperacao,worker,lease_recuperacao) then
    raise exception 'Marcador de recuperação indisponível';
  end if;
  begin
    perform integracao_privada.criar_grupo_simulado(a,op_recuperacao);
    raise exception 'Executor recebeu privilégio de emissão';
  exception when insufficient_privilege then null;
  end;
  reset role;
  execute 'set local role magika_simulador';
  efeito_delegado := integracao_privada.executar_criacao_simulada(a,op_recuperacao);
  if integracao_privada.executar_criacao_simulada(a,op_recuperacao) is distinct from efeito_delegado then
    raise exception 'Emissão repetida criou outro efeito';
  end if;
  execute 'set local role magika_integracao';
  select (efeito_delegado->>'eventoId')::uuid as evento_id,(efeito_delegado->>'namespaceId')::uuid as namespace_id into efeito;
  if public.localizar_efeito_criacao_integracao(a,op_recuperacao)->>'eventoId' is distinct from efeito.evento_id::text
    or public.localizar_efeito_criacao_integracao(a,operacao_b) is not null then
    raise exception 'Descoberta de resposta perdida atravessou o escopo';
  end if;
  if not public.marcar_indeterminada_criacao_integracao(a,op_recuperacao,worker,lease_recuperacao,'Fixture')
    or public.recuperar_jid_criacao_integracao(a,op_recuperacao,efeito.namespace_id,gen_random_uuid()) <> 'prova_indisponivel'
    or public.recuperar_jid_criacao_integracao(a,op_recuperacao,gen_random_uuid(),efeito.evento_id) <> 'prova_indisponivel'
    or public.recuperar_jid_criacao_integracao(a,operacao,efeito.namespace_id,efeito.evento_id) <> 'prova_indisponivel'
    or public.recuperar_jid_criacao_integracao(a,op_recuperacao,efeito.namespace_id,efeito.evento_id) <> 'jid_recuperado'
    or public.recuperar_jid_criacao_integracao(a,op_recuperacao,efeito.namespace_id,efeito.evento_id) <> 'jid_ja_persistido' then
    raise exception 'Recuperação não distinguiu prova legítima, adulterada e replay';
  end if;
  select * into strict resultado from public.reservar_criacao_grupo_whatsapp_integracao(a,turmas[5],worker);
  op_admin := resultado.operacao_id;
  lease_admin := resultado.lease_token;
  if public.preparar_correlacao_criacao_whatsapp_integracao(a,op_admin,worker,lease_admin,
      '7K4M9X2P8D6R3N50','Fixture [MG-7K4M9X2P8D6R3N50]',conta,'INTEGRACAO') <> 'preparado'
    or not public.marcar_inicio_criacao_grupo_whatsapp_integracao(a,op_admin,worker,lease_admin) then
    raise exception 'Marcador de recuperação administrativa indisponível';
  end if;
  reset role;
  execute 'set local role magika_simulador';
  efeito_delegado := integracao_privada.executar_criacao_simulada(a,op_admin);
  select (efeito_delegado->>'eventoId')::uuid as evento_id,(efeito_delegado->>'namespaceId')::uuid as namespace_id into efeito_admin;
  execute 'set local role magika_integracao';
  if not public.marcar_indeterminada_criacao_integracao(a,op_admin,worker,lease_admin,'Fixture') then
    raise exception 'Operação para recuperação administrativa não ficou indeterminada';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',rival,'role','magika_integracao')::text,true);
  if public.recuperar_jid_criacao_integracao(a,op_recuperacao,efeito.namespace_id,efeito.evento_id) <> 'prova_indisponivel'
    or public.recuperar_jid_criacao_integracao(b,operacao_b,efeito.namespace_id,efeito.evento_id) <> 'prova_indisponivel' then
    raise exception 'Outro titular ou escopo reutilizou a prova';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin,'role','magika_integracao')::text,true);
  perform public.revogar_executor_integracao(a,titular,'fixture');
  if public.recuperar_jid_criacao_integracao_admin(a,op_admin,efeito_admin.namespace_id,efeito_admin.evento_id) <> 'jid_recuperado'
    or public.recuperar_jid_criacao_integracao_admin(a,op_recuperacao,efeito.namespace_id,efeito.evento_id) <> 'jid_ja_persistido' then
    raise exception 'Administrador não conseguiu verificar efeito persistido após revogação';
  end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',titular,'role','magika_integracao')::text,true);
  begin
    perform public.recuperar_jid_criacao_integracao(a,op_recuperacao,efeito.namespace_id,efeito.evento_id);
    raise exception 'Executor revogado recuperou operação';
  exception when insufficient_privilege then null;
  end;
  reset role;
  if (select count(*) from public.investigacoes_criacao_whatsapp
    where operacao_id=op_recuperacao and execucao_integracao_id=a and executor_id=titular) <> 1 then
    raise exception 'Investigação perdeu a identidade ou duplicou replay';
  end if;
  if (select count(*) from public.investigacoes_criacao_whatsapp
    where operacao_id=op_admin and execucao_integracao_id=a and executor_id=admin) <> 1 then
    raise exception 'Recuperação administrativa assumiu a identidade original';
  end if;
  if (select count(*) from public.periodos_acesso where execucao_integracao_id=a) <> 1
    or (select count(*) from public.operacoes_grupo_whatsapp where execucao_integracao_id=a and status='processando') <> 1 then
    raise exception 'Presença parcial não separou concessão imediata e inclusão pendente';
  end if;
  if not exists (select 1 from public.grupos_whatsapp where id=grupo_b and execucao_integracao_id=b)
    or (select count(*) from public.operacoes_grupo_whatsapp where grupo_id=grupo_b and execucao_integracao_id=b) <> 2 then
    raise exception 'Confirmação individual perdeu o escopo dos registros gerados';
  end if;

  if (select executor_integracao_lease_id from public.operacoes_criacao_grupo_whatsapp where id=operacao)
    is distinct from titular or (select count(*) from public.participantes_criacao_grupo_whatsapp
      where operacao_criacao_id=operacao and execucao_integracao_id=a) <> 2 then
    raise exception 'Operação ou participantes perderam o vínculo persistido de A';
  end if;
  raise notice 'Reservas de criação: A, B e produção, participantes e identidade do lease verificados.';
end;
$$;

rollback;
