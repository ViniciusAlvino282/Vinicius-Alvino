// Ensaio de contratos com dependencias CRM sinteticas, executado a partir da raiz do repositorio.
import {spawnSync} from 'node:child_process'
import {readFileSync} from 'node:fs'
import {randomBytes} from 'node:crypto'
import assert from 'node:assert/strict'

const c='magika-crm-contratos-'+randomBytes(4).toString('hex')
const db='magika_concorrencia_'+randomBytes(4).toString('hex')
function d(args,input){
  const r=spawnSync('docker',args,{input,encoding:'utf8',maxBuffer:20*1024*1024,timeout:30000})
  if(r.status!==0)throw Error(r.stderr||String(r.error))
  return r.stdout.trim()
}
const sql=(input,args=[])=>d(['exec','-i',c,'psql','-U','postgres','-XAtq','-d',db,'-v','ON_ERROR_STOP=1',...args],input)
const read=p=>readFileSync(p,'utf8')
const ids=['00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000004']
const role=id=>`set role authenticated; set request.jwt.claims='{"sub":"${id}","role":"authenticated"}';`
let started=false
try {
  d(['run','--detach','--rm','--name',c,'-e','POSTGRES_HOST_AUTH_METHOD=trust','-p','127.0.0.1::5432','postgres:17'])
  started=true
  for(let i=0;;i++){
    try{d(['exec',c,'pg_isready','-h','127.0.0.1','-U','postgres']);break}
    catch(e){if(i===40)throw e;await new Promise(r=>setTimeout(r,250))}
  }
  d(['exec',c,'createdb','-U','postgres',db])
  const migrations=[...read('database/tests/run_regressao_local.ps1').matchAll(/Join-Path \$migrationDir "([^"]+)"/g)].map(m=>'database/migrations/'+m[1])
  for(const f of ['database/tests/bootstrap_auth_integracao_local.sql','database/tests/schema_base_supabase.sql','database/tests/patch_indices_17211011.sql',...migrations])sql(read(f))
  sql(`
    create schema magika_private;
    create table magika_private.usuarios_perfis(usuario_id uuid primary key references auth.users(id),perfil text not null,ativo boolean not null,updated_at timestamptz);
    create table magika_private.auditoria_acessos(administrador_id uuid,usuario_alvo_id uuid,perfil_anterior text,perfil_novo text,ativo_anterior boolean,ativo_novo boolean,justificativa text);
    create function magika_private.perfil() returns text language sql stable security definer set search_path='' as
    $$ select perfil from magika_private.usuarios_perfis where usuario_id=auth.uid() and ativo $$;
    insert into auth.users(id) values ${ids.map(i=>"('"+i+"')").join(',')};
    insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo) values
      ('${ids[0]}','administrador',true),('${ids[1]}','administrador',true),
      ('${ids[2]}','operador',true),('${ids[3]}','administrador',false);
    create function magika_private.crm_alterar_modelo_ativo(uuid,boolean) returns boolean language sql as $$select true$$;
    create function magika_private.crm_previsualizar_modelo_mensagem(text,jsonb) returns text language sql as $$select 'fixture'::text$$;
    create function magika_private.crm_historico_modelo_mensagem(uuid,integer) returns integer language sql as $$select 0$$;
    create function magika_private.auditar_preferencias_usuario() returns integer language sql as $$select 0$$;
    alter default privileges for role postgres in schema public grant select on tables to anon,authenticated;
    alter default privileges for role postgres in schema public grant usage on sequences to anon,authenticated;
    alter default privileges for role postgres in schema public grant execute on functions to anon,authenticated;
  `)
  for(const f of ['crm_atualizar_usuario_acesso_revalidacao','privilegios_api_defaults','crm_pagamentos_pagina','crm_indicadores_comerciais']){
    sql(read('database/revisoes/'+f+'.sql'))
    console.log('Aplicada em fixture:',f)
  }
  sql('revoke all on function public.crm_atualizar_usuario_acesso(uuid,text,boolean,text) from public,anon; grant execute on function public.crm_atualizar_usuario_acesso(uuid,text,boolean,text) to authenticated;')
  sql(`
    insert into public.alunos(id,nome,telefone) values
      ('00000000-0000-4000-8000-000000001000','Aluno fixture comercial','+558170000900');
    with mes as (
      select date_trunc('month',now() at time zone 'America/Sao_Paulo') as inicio
    ), casos as (
      select * from mes cross join lateral (values
        (1,'aprovado','BRL',inicio,10),
        (2,'aprovado','BRL',inicio+interval '1 month -1 microsecond',30),
        (3,'aprovado','BRL',inicio+interval '1 month',90),
        (4,'aprovado','BRL',inicio-interval '1 microsecond',90),
        (5,'aprovado','BRL',null,90),
        (6,'aprovado','USD',inicio,90),
        (7,'estornado','BRL',inicio,90)
      ) x(n,status,moeda,pago_em,valor)
    )
    insert into public.pagamentos(aluno_id,valor,moeda,status,provedor,
      referencia_externa,pago_em,comprado_em)
    select '00000000-0000-4000-8000-000000001000',valor,moeda,status,'manual',
      'fixture-comercial-'||n,pago_em at time zone 'America/Sao_Paulo',now()+make_interval(days=>n)
    from casos;
  `)
    sql(read('database/revisoes/teste_negativas_rpc_comerciais.sql'))
  for(const i of [0,2]){
    const dados=JSON.parse(sql(role(ids[i])+"select public.crm_indicadores_comerciais(100);"))
    assert.deepEqual([dados.quantidade,dados.recebimentos_aprovados_brl,dados.ticket_medio_brl,dados.percentual_meta],[2,40,20,40])
    const referencias=[0,1,2,3,4,5,6].map(offset=>sql(role(ids[i])+
      "select public.crm_pagamentos_pagina(1,"+offset+")->'itens'->0->>'referencia_externa';"))
    assert.deepEqual(referencias,['fixture-comercial-7','fixture-comercial-6','fixture-comercial-5',
      'fixture-comercial-4','fixture-comercial-3','fixture-comercial-2','fixture-comercial-1'])
  }
  assert.equal(sql("select count(*) from public.pagamentos where referencia_externa='fixture-comercial-5' and pago_em is null;"),'1')
  for(const i of [0,2])sql(read('database/revisoes/teste_positivas_rpc_comerciais.sql'),['-v','usuario_fixture='+ids[i]])
  for(const fn of ['crm_pagamentos_pagina(1,0)','crm_indicadores_comerciais(50000)',`crm_atualizar_usuario_acesso('${ids[2]}','operador',true,'justificativa fixture')`]){
    assert.throws(()=>sql(role(ids[3])+'select public.'+fn+';'),/Acesso negado/)
  }
  assert.throws(()=>sql(role(ids[2])+`select public.crm_atualizar_usuario_acesso('${ids[1]}','operador',true,'justificativa fixture');`),/Acesso negado/)
  assert.throws(()=>sql(role(ids[0])+`select public.crm_atualizar_usuario_acesso('${ids[0]}','operador',true,'justificativa fixture');`),/Parâmetros inválidos/)
  assert.equal(sql(`begin; ${role(ids[0])}
    select public.crm_atualizar_usuario_acesso('${ids[1]}','operador',true,'justificativa fixture')->>'perfil';
    reset role;
    select count(*) from magika_private.auditoria_acessos where usuario_alvo_id='${ids[1]}';
    rollback;`),'operador\n1')
  sql(`do $$ begin
    if has_function_privilege('anon','magika_private.crm_alterar_modelo_ativo(uuid,boolean)','execute')
      or not has_function_privilege('authenticated','magika_private.crm_alterar_modelo_ativo(uuid,boolean)','execute')
      or has_function_privilege('authenticated','magika_private.auditar_preferencias_usuario()','execute')
    then raise exception 'privilegio de rotina divergente';end if;
  end $$;
  create table public.etapa14_acl_probe(x int);
  create sequence public.etapa14_acl_seq;
  do $$ begin
    if has_table_privilege('anon','public.etapa14_acl_probe','select')
      or has_table_privilege('authenticated','public.etapa14_acl_probe','select')
      or has_sequence_privilege('anon','public.etapa14_acl_seq','usage')
      or has_sequence_privilege('authenticated','public.etapa14_acl_seq','usage')
    then raise exception 'default privilege divergente';end if;
  end $$;`)
  console.log('Contratos comerciais e administrativos, negativos e ACL dirigidas passaram na fixture.')
  const port=d(['port',c,'5432/tcp']).split(':').pop()
  const r=spawnSync(process.execPath,['--test','test/concorrenciaAdministrativaEtapa14.test.js'],{stdio:'inherit',env:{
    ...process.env,MAGIKA_CONCORRENCIA_DATABASE_URL:'postgresql://postgres@127.0.0.1:'+port+'/'+db,
    MAGIKA_CONCORRENCIA_DESCARTAVEL:'SIM',MAGIKA_FIXTURE_ADMIN_A:ids[0],
    MAGIKA_FIXTURE_ADMIN_B:ids[1],MAGIKA_FIXTURE_OPERADOR:ids[2]
  }})
  assert.equal(r.status,0)
  assert.equal(sql("select count(*) from magika_private.auditoria_acessos;"),'1')
  assert.equal(sql("select count(*) from pg_stat_activity where datname=current_database() and pid<>pg_backend_pid();"),'0')
  console.log('Uma alteração auditada pelo vencedor e zero sessões PostgreSQL residuais.')
}finally{
  if(started)d(['stop',c])
}
