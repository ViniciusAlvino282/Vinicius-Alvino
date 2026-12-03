import {spawnSync} from 'node:child_process'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { Client } from 'pg'

const revisoes = new URL('../revisoes/',import.meta.url)
const ids = Array.from({length:4}, (_,i) => '00000000-0000-4000-8000-00000000000'+(i+1))
const [admin,adminB,operador,inativo] = ids
const carregar = arquivo => readFileSync(new URL(arquivo+'.sql',revisoes),'utf8')

async function como(client, role, id, teste) {
  await client.query('BEGIN')
  try {
    await client.query("SELECT set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:id,role})])
    await client.query('SET LOCAL ROLE '+role)
    return await teste()
  } finally {
    await client.query('ROLLBACK')
  }
}

async function concorrencia(a,connectionString,esperado,{repetivel=false}={}) {
  const b = new Client({connectionString,statement_timeout:8000})
  let pendente
  await b.connect()
  try {
    await a.query('BEGIN ISOLATION LEVEL READ COMMITTED')
    await a.query('SELECT pg_advisory_xact_lock(991027011)')
    await a.query("UPDATE magika_private.usuarios_perfis SET perfil='operador' WHERE usuario_id=$1",[admin])
    await a.query("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",[adminB])

    await b.query(repetivel ? 'BEGIN ISOLATION LEVEL REPEATABLE READ' : 'BEGIN ISOLATION LEVEL READ COMMITTED')
    await b.query("SELECT set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:admin,role:'authenticated'})])
    await b.query('SET LOCAL ROLE authenticated')
    const {rows:[antes]} = await b.query('SELECT magika_private.perfil() AS perfil')
    assert.equal(antes.perfil,'administrador')
    pendente = b.query("SELECT public.crm_atualizar_usuario_acesso($1,'operador',false,'Fixture concorrencia do catalogo') AS resultado",
      [operador]).then(r=>({resultado:r.rows[0].resultado}),erro=>({code:erro.code}))
    let esperou = false
    for (let tentativa=0; tentativa<100; tentativa++) {
      const {rows:[r]} = await a.query('SELECT $1::int=ANY(pg_blocking_pids($2::int)) AS espera',[a.processID,b.processID])
      if (r.espera) { esperou = true; break }
      await new Promise(resolve=>setTimeout(resolve,30))
    }
    assert.ok(esperou,'A RPC autenticada deve aguardar o lock da troca de titular')
    await a.query('COMMIT')
    if (esperado) assert.deepEqual(await pendente,{code:esperado})
    else assert.deepEqual(await pendente,{resultado:{usuario_id:operador,perfil:'operador',ativo:false}})
    await b.query('ROLLBACK')
    const {rows:[estado]} = await a.query(`SELECT
      (SELECT usuario_id FROM magika_private.usuarios_perfis WHERE perfil='administrador' AND ativo) titular,
      (SELECT ativo FROM magika_private.usuarios_perfis WHERE usuario_id=$1) alvo_ativo,
      (SELECT count(*)::int FROM magika_private.auditoria_acessos) auditoria`,[operador])
    assert.deepEqual(estado,{titular:adminB,alvo_ativo:true,auditoria:0})
  } finally {
    await a.query('ROLLBACK')
    await pendente
    await b.end()
  }
  await a.query('BEGIN')
  try {
    await a.query("UPDATE magika_private.usuarios_perfis SET perfil='operador' WHERE usuario_id=$1",[adminB])
    await a.query("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",[admin])
    await a.query('COMMIT')
  } catch (erro) { await a.query('ROLLBACK'); throw erro }
}

async function praticarAcl(client, tabelasAdicionais) {
  const {rows} = await client.query(`SELECT count(*) FILTER (WHERE c.relrowsecurity)::int ativos,
    count(*) FILTER (WHERE c.relforcerowsecurity)::int forcas,count(*)::int tabelas,
    count(*) FILTER (WHERE has_table_privilege('anon',c.oid,'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN')
      OR has_table_privilege('authenticated',c.oid,'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, MAINTAIN'))::int concessoes
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE c.relkind='r' AND n.nspname IN ('public','magika_private');`)
  const total = 30 + tabelasAdicionais.length
  assert.deepEqual(rows[0],{ativos:total,forcas:0,tabelas:total,concessoes:0})
  for (const tabela of tabelasAdicionais) {
    const {rows:[extra]} = await client.query(
      "SELECT relkind FROM pg_class WHERE oid = to_regclass($1)", [tabela],
    )
    assert.equal(extra?.relkind,'r')
    for (const role of ['anon','authenticated','service_role']) {
      for (const direito of ['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) {
        const {rows:[acl]} = await client.query(
          "SELECT has_table_privilege($1,$2,$3) AS acesso",
          [role,tabela,direito],
        )
        const esperado=role==='service_role' && tabela==='public.investigacoes_criacao_whatsapp' && direito==='SELECT'
        assert.equal(acl.acesso,esperado,role+' '+tabela+' '+direito)
      }
      const {rows:colunas}=await client.query(
        "SELECT attname FROM pg_attribute WHERE attrelid=to_regclass($1) AND attnum>0 AND NOT attisdropped ORDER BY attname",[tabela])
      for(const {attname} of colunas) for(const direito of ['SELECT','INSERT','UPDATE','REFERENCES']){
        const {rows:[acl]}=await client.query("SELECT has_column_privilege($1,$2,$3,$4) AS acesso",[role,tabela,attname,direito])
        const esperado=role==='service_role' && direito==='SELECT' &&
          (tabela==='public.investigacoes_criacao_whatsapp' ||
          (tabela==='public.participantes_criacao_grupo_whatsapp' && ['operacao_criacao_id','aluno_id','jid_planejado','ordem'].includes(attname)))
        // O ensaio historico de quatro migrations nao inclui a correlacao hibrida.
        const correlacao=tabelasAdicionais.includes('public.investigacoes_criacao_whatsapp')
        assert.equal(acl.acesso,esperado && correlacao,role+' '+tabela+'.'+attname+' '+direito)
      }
    }
  }
  for (const role of ['anon','authenticated']) {
    await assert.rejects(como(client,role,operador,()=>client.query('SELECT 1 FROM public.pagamentos')), {code:'42501'})
    await assert.rejects(como(client,role,operador,()=>client.query('SELECT 1 FROM magika_private.usuarios_perfis')), {code:'42501'})
  }

  await client.query('BEGIN')
  try {
    const {rows:[controle]} = await client.query('SELECT count(*)::int AS total FROM public.pagamentos')
    assert.ok(controle.total>0)
    await client.query('GRANT SELECT ON public.pagamentos TO authenticated')
    await client.query('SET LOCAL ROLE authenticated')
    const {rows:[rls]} = await client.query('SELECT count(*)::int AS total FROM public.pagamentos')
    assert.equal(rls.total,0)
  } finally { await client.query('ROLLBACK') }

  for (const owner of ['postgres','supabase_admin']) {
    await client.query('BEGIN')
    try {
      await client.query('GRANT CREATE ON SCHEMA public TO supabase_admin')
      await client.query('SET LOCAL ROLE '+owner)
      await client.query(`CREATE TABLE public.etapa14_acl_probe(x int);
        CREATE SEQUENCE public.etapa14_acl_seq;
        CREATE FUNCTION public.etapa14_acl_fn() RETURNS int LANGUAGE sql AS $$SELECT 1$$;`)
      const {rows:[acl]} = await client.query(`SELECT has_table_privilege('anon','public.etapa14_acl_probe','select') AS tabela,
        has_sequence_privilege('authenticated','public.etapa14_acl_seq','usage') AS sequencia,
        has_function_privilege('anon','public.etapa14_acl_fn()','execute') AS funcao,
        has_table_privilege('service_role','public.etapa14_acl_probe','select') AS servico`)
      const mantido = owner === 'supabase_admin'
      assert.deepEqual(acl,{tabela:mantido,sequencia:mantido,funcao:true,servico:true})
    } finally { await client.query('ROLLBACK') }
  }
}

export async function homologarContratos(client,connectionString,psql,{tabelasAdicionais=[],executorAplicado=false}={}) {
  const sql = (consulta,args)=>client.query(consulta,args)
  await sql(`INSERT INTO auth.users(id) SELECT unnest($1::uuid[])`,[ids])
  await sql(`INSERT INTO magika_private.usuarios_perfis(usuario_id,perfil,ativo)
    VALUES ($1,'administrador',true),($2,'operador',true),($3,'operador',true),($4,'administrador',false)`,ids)

  await assert.rejects(sql("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",
    [adminB]),{code:'23505',constraint:'magika_admin_unico'})
  await concorrencia(client,connectionString,null)
  console.log('Controle original: sess?o revogada autorizou a altera??o, revertida pela fixture.')

  for (const arquivo of ['crm_atualizar_usuario_acesso_revalidacao','privilegios_api_defaults',
    'crm_pagamentos_pagina','crm_indicadores_comerciais']) {
    await sql(carregar(arquivo))
  }

  const alterar = (ator,alvo,perfil='operador',justificativa='  Motivo sintetico de homologacao  ') =>
    como(client,'authenticated',ator,async ()=>{
      const {rows:[r]} = await sql('SELECT public.crm_atualizar_usuario_acesso($1,$2,true,$3) AS resposta',[alvo,perfil,justificativa])
      const {rows:[evento]} = await sql('RESET ROLE; SELECT justificativa FROM magika_private.auditoria_acessos ORDER BY created_at DESC LIMIT 1').then(result=>result.at(-1))
      return [r.resposta,evento.justificativa]
    })
  assert.deepEqual(await alterar(admin,adminB),[{usuario_id:adminB,ativo:true,perfil:'operador'},'Motivo sintetico de homologacao'])
  await assert.rejects(alterar(admin,admin),{code:'22023'})
  await assert.rejects(alterar(admin,adminB,'superadmin'),{code:'22023'})
  await assert.rejects(alterar(admin,adminB,'operador','curta'),{code:'22023'})
  await assert.rejects(alterar(admin,'00000000-0000-4000-8000-000000000099'),{code:'P0002'})
  await assert.rejects(alterar(operador,adminB),{code:'42501'})
  await assert.rejects(alterar(inativo,adminB),{code:'42501'})
  await assert.rejects(como(client,'anon',admin,()=>sql("SELECT public.crm_atualizar_usuario_acesso($1,'operador',true,'Motivo sintetico')",[adminB])),{code:'42501'})

  await concorrencia(client,connectionString,'42501')
  await concorrencia(client,connectionString,'40001',{repetivel:true})
  await sql('BEGIN')
  try {
    await sql("UPDATE magika_private.usuarios_perfis SET perfil='operador' WHERE usuario_id=$1",[admin])
    await sql("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",[adminB])
    await sql('COMMIT')
  } catch (erro) { await sql('ROLLBACK'); throw erro }
  const condicional=spawnSync(process.execPath,['--test','test/concorrenciaAdministrativaEtapa14.test.js'],{
    stdio:'inherit',timeout:35000,env:{...process.env,MAGIKA_CONCORRENCIA_DATABASE_URL:connectionString,
      MAGIKA_CONCORRENCIA_DESCARTAVEL:'SIM',MAGIKA_FIXTURE_ADMIN_A:admin,MAGIKA_FIXTURE_ADMIN_B:adminB,
      MAGIKA_FIXTURE_OPERADOR:operador}
  })
  if(condicional.error)throw condicional.error
  assert.equal(condicional.status,0)
  // O condicional restaura seu titular inicial (adminB). Os contratos seguintes
  // usam admin; restabelecer a fixture original atomicamente, sem alterar ACL.
  await sql('BEGIN')
  try {
    const {rows:[estado]} = await sql("SELECT usuario_id FROM magika_private.usuarios_perfis WHERE perfil='administrador' AND ativo")
    assert.equal(estado.usuario_id,adminB)
    await sql("UPDATE magika_private.usuarios_perfis SET perfil='operador' WHERE usuario_id=$1",[adminB])
    await sql("UPDATE magika_private.usuarios_perfis SET perfil='administrador' WHERE usuario_id=$1",[admin])
    const {rows:[restaurado]} = await sql("SELECT usuario_id FROM magika_private.usuarios_perfis WHERE perfil='administrador' AND ativo")
    assert.equal(restaurado.usuario_id,admin)
    await sql('COMMIT')
  } catch (erro) { await sql('ROLLBACK'); throw erro }
  console.log('RPC revisada: lock observado, SQLSTATE 42501 em READ COMMITTED e 40001 em REPEATABLE READ, alvo e auditoria preservados.')

  await sql(`
    INSERT INTO public.alunos(id,nome,telefone) VALUES
      ('00000000-0000-4000-8000-000000001000','Aluno fixture comercial','+558170000900');
    WITH mes AS (
      SELECT date_trunc('month',now() AT TIME ZONE 'America/Sao_Paulo') AS inicio
    ), casos AS (
      SELECT * FROM mes CROSS JOIN LATERAL (VALUES
        (1,'aprovado','BRL',inicio,10),
        (2,'aprovado','BRL',inicio+interval '1 month -1 microsecond',30),
        (3,'aprovado','BRL',inicio+interval '1 month',90),
        (4,'aprovado','BRL',inicio-interval '1 microsecond',90),
        (5,'aprovado','BRL',null,90),
        (6,'aprovado','USD',inicio,90),
        (7,'estornado','BRL',inicio,90)
      ) x(n,status,moeda,pago_em,valor)
    )
    INSERT INTO public.pagamentos(aluno_id,valor,moeda,status,provedor,referencia_externa,pago_em,comprado_em)
    SELECT '00000000-0000-4000-8000-000000001000',valor,moeda,status,'manual',
      'fixture-comercial-'||n,pago_em AT TIME ZONE 'America/Sao_Paulo',now()+make_interval(days=>n)
    FROM casos;
  `)
  psql(carregar('teste_negativas_rpc_comerciais'))
  for (const ator of [admin,operador]) {
    psql(carregar('teste_positivas_rpc_comerciais'),['-v','usuario_fixture='+ator])
    await como(client,'authenticated',ator,async ()=>{
      const {rows:[r]} = await sql('SELECT public.crm_indicadores_comerciais(100) AS dados')
      const d=r.dados
      assert.deepEqual([d.quantidade,d.recebimentos_aprovados_brl,d.ticket_medio_brl,d.percentual_meta],[2,40,20,40])
      const {rows} = await sql(`SELECT public.crm_pagamentos_pagina(1,n)->'itens'->0->>'referencia_externa' AS ref
        FROM generate_series(0,6) n ORDER BY n`)
      assert.deepEqual(rows.map(x=>x.ref),[7,6,5,4,3,2,1].map(x=>'fixture-comercial-'+x))
      const {rows:[wrapper]} = await sql("SELECT public.crm_previsualizar_modelo_mensagem('Ola {nome_aluno}', '{\"nome_aluno\":\"Fixture\"}') AS mensagem")
      assert.equal(wrapper.mensagem,'Ola Fixture')
      const {rows:[historico]} = await sql("SELECT public.crm_historico_modelo_mensagem($1) AS dados",[ator])
      assert.deepEqual(historico.dados,[])
    })
  }
  await assert.rejects(como(client,'authenticated',inativo,()=>sql('SELECT public.crm_pagamentos_pagina(1,0)')),{code:'42501'})
  await assert.rejects(como(client,'authenticated',inativo,()=>sql('SELECT public.crm_indicadores_comerciais(100)')),{code:'42501'})

  const {rows:[bot]} = await sql("INSERT INTO public.bots(nome) VALUES ('Fixture ACL') RETURNING id")
  const {rows:[config]} = await sql(`INSERT INTO public.configuracoes_notificacoes(bot_id,tipo_notificacao,mensagem)
    VALUES ($1,'mensagem_manual','Fixture ACL') RETURNING id`,[bot.id])
  await como(client,'authenticated',admin,async ()=>{
    const {rows:[r]} = await sql("SELECT public.crm_alterar_modelo_ativo($1,false)->>'ativo' AS ativo",[config.id])
    assert.equal(r.ativo,'false')
  })
  await assert.rejects(como(client,'authenticated',operador,()=>sql('SELECT public.crm_alterar_modelo_ativo($1,false)',[config.id])),{code:'42501'})
  await assert.rejects(como(client,'anon',admin,()=>sql("SELECT public.crm_previsualizar_modelo_mensagem('Fixture')")),{code:'42501'})

  const {rows:[acl]} = await sql(`SELECT
    has_function_privilege('anon','magika_private.crm_alterar_modelo_ativo(uuid,boolean)','execute') AS anon_alterar,
    has_function_privilege('authenticated','magika_private.crm_alterar_modelo_ativo(uuid,boolean)','execute') AS autenticado_alterar,
    has_function_privilege('authenticated','magika_private.auditar_preferencias_usuario()','execute') AS autenticado_auditar`)
  assert.deepEqual(acl,{anon_alterar:false,autenticado_alterar:true,autenticado_auditar:false})
  // Testar consumidores reais do trigger e adaptadores de curso com papeis autenticados.
  for (const ator of [admin,operador]) {
    await como(client,'authenticated',ator,async ()=>{
      const {rows:[p]} = await sql("SELECT public.crm_salvar_preferencias_pessoais('escuro','grande') AS dados")
      assert.deepEqual(p.dados,{tema:'escuro',tamanho_fonte:'grande'})
      await sql("SELECT public.crm_salvar_preferencias_pessoais('claro','normal')")
      await sql("SELECT public.crm_salvar_preferencias_pessoais('claro','normal')")
      const {rows:[curso]} = await sql("SELECT public.crm_curso_salvar_form_mvp($1::jsonb) AS id",[JSON.stringify({nome:'Curso fixture ACL',formato:'turma'})])
      assert.ok(curso.id)
      const {rows:[edicao]} = await sql("SELECT public.crm_curso_salvar_form_mvp($1::text) AS id",[JSON.stringify({id:curso.id,nome:'Curso fixture editado',formato:'gravado'})])
      assert.equal(edicao.id,curso.id)
      await sql('RESET ROLE')
      const {rows:[registro]} = await sql('SELECT nome,formato FROM public.cursos WHERE id=$1',[curso.id])
      assert.deepEqual(registro,{nome:'Curso fixture editado',formato:'gravado'})
      const {rows:[auditoria]} = await sql("SELECT count(*)::int AS total FROM magika_private.auditoria_preferencias_usuario WHERE usuario_id=$1",[ator])
      assert.equal(auditoria.total,2)
      const {rows:[final]} = await sql("SELECT tema,tamanho_fonte FROM magika_private.preferencias_usuario WHERE usuario_id=$1",[ator])
      assert.deepEqual(final,{tema:'claro',tamanho_fonte:'normal'})
    })
    for (const tipo of ['jsonb','text']) {
      await assert.rejects(como(client,'authenticated',ator,()=>sql('SELECT public.crm_curso_salvar_form_mvp($1::'+tipo+')',['{}'])),{code:'P0001'})
    }
  }
  for (const tipo of ['jsonb','text']) {
    for (const [role,ator] of [['anon',admin],['authenticated',inativo]]) {
      await assert.rejects(como(client,role,ator,()=>sql('SELECT public.crm_curso_salvar_form_mvp($1::'+tipo+')',[JSON.stringify({nome:'Curso negado'})])),{code:'42501'})
    }
  }
  console.log('OK trigger de preferencias: admin e operador, insert/update e idempotencia; cursos: duas sobrecargas, persistencia e negativas')
  // Proposta de encapsulamento exclusivamente no laboratorio, sem migration remota.
  assert.match((await sql('SELECT current_database() AS banco')).rows[0].banco,/^magika_concorrencia_[a-f0-9]{10}$/)
  const verificarNotificacoes = async () => {
    const {rows:[acl]} = await sql(`SELECT
      has_schema_privilege('service_role','magika_private','USAGE') AS schema_privado,
      has_function_privilege('anon','public.gerar_notificacoes_automaticas()','EXECUTE') AS anon,
      has_function_privilege('authenticated','public.gerar_notificacoes_automaticas()','EXECUTE') AS autenticado,
      has_function_privilege('service_role','public.gerar_notificacoes_automaticas()','EXECUTE') AS servico,
      pg_get_userbyid(proowner) AS dono, proconfig AS config, prosecdef AS definer
      FROM pg_proc WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure`)
    assert.deepEqual(acl,{schema_privado:false,anon:false,autenticado:false,servico:true,dono:'magika_executor_notificacoes',config:['search_path=""'],definer:true})
  }
  const executor='magika_executor_notificacoes'
  if (!executorAplicado) {
  // Papel exclusivo do laboratorio: sem login, sem bypass e sem privilegios destrutivos.
  await sql(`CREATE ROLE ${executor} NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
    GRANT USAGE ON SCHEMA public,magika_private TO ${executor};
    GRANT EXECUTE ON FUNCTION public.processar_acessos_vencidos(),
      magika_private.antecedencia_notificacao_futura(text,integer),
      magika_private.modelo_notificacao_bot_unico(text),
      magika_private.renderizar_notificacao_futura(text,text,text,text,text,text,timestamptz),
      magika_private.crm_validar_modelo_mensagem(text) TO ${executor};`)
  const leitura={
    alunos:'id,nome', cursos:'id,nome', matriculas:'id,curso_id', turmas:'id,nome,curso_id',
    grupos_whatsapp:'id,nome,turma_id', bots:'id,ativo,habilitado_operacao',
    configuracoes_notificacoes:'bot_id,tipo_notificacao,mensagem,antecedencia_dias,ativo',
    periodos_acesso:'id,aluno_id,grupo_id,matricula_id,status,termina_em',
    participacoes_grupo:'id,aluno_id,grupo_id,status',
    notificacoes:'chave_evento', operacoes_grupo_whatsapp:'aluno_id,grupo_id,acao,status'
  }
  for(const [tabela,colunas] of Object.entries(leitura)) {
    await sql(`GRANT SELECT (${colunas}) ON public.${tabela} TO ${executor};
      CREATE POLICY etapa15_executor_leitura ON public.${tabela} FOR SELECT TO ${executor} USING (true)`)
  }
  for(const tabela of ['periodos_acesso','participacoes_grupo']) {
    const filtro=tabela==='periodos_acesso'?"status='ativo' AND termina_em<=now()":"status='membro'"
    const novo=tabela==='periodos_acesso'?"status='vencido'":"status='remocao_pendente'"
    await sql(`GRANT UPDATE (status) ON public.${tabela} TO ${executor};
      CREATE POLICY etapa15_executor_atualizacao ON public.${tabela} FOR UPDATE TO ${executor} USING (${filtro}) WITH CHECK (${novo})`)
  }
  for(const [tabela,colunas,filtro] of [
    ['notificacoes','aluno_id,grupo_id,periodo_acesso_id,tipo,canal,status,chave_evento,mensagem,dados,agendada_para',"canal='whatsapp' AND status='pendente' AND tipo IN ('acesso_proximo_vencimento','acesso_vencido','remocao_pendente')"],
    ['operacoes_grupo_whatsapp','pagamento_id,matricula_id,aluno_id,grupo_id,acao,status,agendada_para',"acao='remover' AND status='pendente' AND pagamento_id IS NULL AND matricula_id IS NULL"]
  ]) {
    await sql(`GRANT INSERT (${colunas}) ON public.${tabela} TO ${executor};
      CREATE POLICY etapa15_executor_insercao ON public.${tabela} FOR INSERT TO ${executor} WITH CHECK (${filtro})`)
  }
  await sql(`GRANT CREATE ON SCHEMA public TO ${executor};
    ALTER FUNCTION public.gerar_notificacoes_automaticas() OWNER TO ${executor};
    REVOKE CREATE ON SCHEMA public FROM ${executor}`)
  }
  const {rows:[papel]}=await sql("SELECT rolcanlogin,rolsuper,rolcreatedb,rolcreaterole,rolreplication,rolbypassrls FROM pg_roles WHERE rolname=$1",[executor])
  assert.ok(papel && Object.values(papel).every(v=>v===false))
  const {rows:[destrutivos]}=await sql(`SELECT count(*)::int AS total FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','p')
    AND has_table_privilege($1,c.oid,'DELETE,TRUNCATE')`,[executor])
  assert.equal(destrutivos.total,0)
  for(const consulta of ['SELECT * FROM public.pagamentos','SELECT * FROM magika_private.usuarios_perfis',
    'SELECT telefone FROM public.alunos','UPDATE public.periodos_acesso SET termina_em=now()',
    'DELETE FROM public.notificacoes','TRUNCATE public.notificacoes']) {
    await assert.rejects(como(client,executor,null,()=>sql(consulta)),{code:'42501'})
  }
  for(const role of ['anon','authenticated','service_role']) {
    const {rows:[membro]}=await sql("SELECT pg_has_role($1,$2,'MEMBER') AS permitido",[role,executor])
    assert.equal(membro.permitido,false)
  }
  // Inventario efetivo inclui heranca de PUBLIC, nao apenas grants explicitos.
  const auditarExecutor=async()=>{
    const {rows:funcoes}=await sql(`SELECT n.nspname||'.'||p.proname AS nome,
      oidvectortypes(p.proargtypes) AS argumentos
      FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname IN ('public','magika_private') AND has_function_privilege($1,p.oid,'EXECUTE')
      ORDER BY 1,2`,[executor])
    assert.deepEqual(funcoes.map(f=>f.nome+'('+f.argumentos+')').sort(),[
      'public.gerar_notificacoes_automaticas()',
      'public.processar_acessos_vencidos()',
      'magika_private.antecedencia_notificacao_futura(text, integer)',
      'magika_private.modelo_notificacao_bot_unico(text)',
      'magika_private.renderizar_notificacao_futura(text, text, text, text, text, text, timestamp with time zone)',
      'magika_private.crm_validar_modelo_mensagem(text)'
    ].sort())
    const {rows:[schema]}=await sql("SELECT has_schema_privilege($1,'public','CREATE') AS publico,has_schema_privilege($1,'magika_private','CREATE') AS privado",[executor])
    assert.deepEqual(schema,{publico:false,privado:false})
    console.log('OK executor: seis funcoes efetivas permitidas, sem CREATE nos schemas')
  }
  await auditarExecutor()
  if (!executorAplicado) await sql('ALTER FUNCTION public.gerar_notificacoes_automaticas() SECURITY DEFINER')
  await verificarNotificacoes()
  for(const [role,ator] of [['anon',admin],['authenticated',admin],['authenticated',operador]]) {
    await assert.rejects(como(client,role,ator,()=>sql('SELECT * FROM public.gerar_notificacoes_automaticas()')),{code:'42501'})
  }
  // Exercitar consumidores indiretos sob ACL reduzida, com fixtures revertidas.
  for (const ator of [admin,operador]) {
    await assert.rejects(como(client,'authenticated',ator,()=>sql("SELECT public.crm_previsualizar_modelo_mensagem('{variavel_invalida}')")),{code:'22023'})
  }
  await sql('BEGIN')
  try {
    const {rows:[b]} = await sql("INSERT INTO public.bots(nome,telefone,ativo,habilitado_operacao) VALUES ('Bot sintetico ACL','+558170000991',true,true) RETURNING id")
    await sql("INSERT INTO public.configuracoes_notificacoes(bot_id,tipo_notificacao,mensagem,antecedencia_dias,ativo) VALUES ($1,'acesso_proximo_vencimento','Ola {nome_aluno} - {nome_grupo}',2,true)",[b.id])
    const {rows:[a]} = await sql("INSERT INTO public.alunos(nome,telefone) VALUES ('Aluno notificacao ACL','+558170000992') RETURNING id")
    const {rows:[g]} = await sql("INSERT INTO public.grupos_whatsapp(nome) VALUES ('Grupo notificacao ACL') RETURNING id")
    const {rows:periodos} = await sql("INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em) SELECT $1,$2,now()-interval '1 day',now()+n*interval '1 day' FROM unnest(ARRAY[1,4]) n RETURNING id,termina_em",[a.id,g.id])
    const {rows:[vencido]}=await sql("INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em) VALUES ($1,$2,now()-interval '3 days',now()-interval '1 day') RETURNING id",[a.id,g.id])
    await sql('SET LOCAL ROLE service_role')
    await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    const {rows:primeiras} = await sql("SELECT mensagem FROM public.notificacoes WHERE aluno_id=$1 AND tipo='acesso_proximo_vencimento'",[a.id])
    assert.deepEqual(primeiras,[{mensagem:'Ola Aluno notificacao ACL - Grupo notificacao ACL'}])
    await sql('RESET ROLE')
    await sql("UPDATE public.configuracoes_notificacoes SET ativo=false WHERE bot_id=$1",[b.id])
    await sql('SET LOCAL ROLE service_role')
    await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    const {rows:segundas} = await sql("SELECT mensagem FROM public.notificacoes WHERE aluno_id=$1 AND tipo='acesso_proximo_vencimento' ORDER BY mensagem",[a.id])
    assert.equal(segundas.length,2)
    assert.ok(segundas.some(x=>x.mensagem.includes('está próximo do vencimento')))
    // O pg_cron remoto executa esta RPC como postgres (job 1).
    await sql('RESET ROLE')
    const {rows:[identidadeCron]}=await sql('SELECT current_user AS papel')
    assert.equal(identidadeCron.papel,'postgres')
    const {rows:resultadoCron}=await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    assert.equal(resultadoCron.length,3)
    assert.ok(resultadoCron.every(r=>Number(r.quantidade)===0),'Reprocessamento cron deve ser idempotente')
    const {rows:[novoPeriodo]}=await sql("INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em) VALUES ($1,$2,now()-interval '1 day',now()+interval '6 days') RETURNING id",[a.id,g.id])
    await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    const {rows:[avisoCron]}=await sql("SELECT count(*)::int AS total FROM public.notificacoes WHERE periodo_acesso_id=$1 AND tipo='acesso_proximo_vencimento'",[novoPeriodo.id])
    assert.equal(avisoCron.total,1)
    await sql('SELECT * FROM public.gerar_notificacoes_automaticas()')
    const {rows:[repeticaoCron]}=await sql("SELECT count(*)::int AS total FROM public.notificacoes WHERE periodo_acesso_id=$1 AND tipo='acesso_proximo_vencimento'",[novoPeriodo.id])
    assert.equal(repeticaoCron.total,1)
    console.log('OK consumidor pg_cron simulado: postgres, nova notificacao e idempotencia')
    await sql('SET LOCAL ROLE service_role')
    const {rows:[estado]}=await sql("SELECT status FROM public.periodos_acesso WHERE id=$1",[vencido.id])
    assert.equal(estado.status,'vencido')
    const {rows:[aviso]}=await sql("SELECT count(*)::int AS total FROM public.notificacoes WHERE periodo_acesso_id=$1 AND tipo='acesso_vencido'",[vencido.id])
    assert.equal(aviso.total,1)
    console.log('OK notificacoes: consumidor service_role, modelo, antecedencia, fallback e idempotencia')
  } finally { await sql('ROLLBACK') }
  await sql('BEGIN')
  try {
    const {rows:[c1]}=await sql("INSERT INTO public.cursos(nome,formato) VALUES ('Curso vinculo A','turma') RETURNING id")
    const {rows:[c2]}=await sql("INSERT INTO public.cursos(nome,formato) VALUES ('Curso vinculo B','turma') RETURNING id")
    const {rows:[m]}=await sql("INSERT INTO public.curso_modulos(curso_id,titulo) VALUES ($1,'Modulo A') RETURNING id",[c1.id])
    const {rows:[a]}=await sql("INSERT INTO public.curso_aulas(modulo_id,titulo) VALUES ($1,'Aula A') RETURNING id",[m.id])
    const {rows:[t1]}=await sql("INSERT INTO public.turmas(curso_id,nome,data_inicio,hora_inicio,inicio_em) VALUES ($1,'Turma A',current_date,'20:00',now()) RETURNING id",[c1.id])
    const {rows:[t2]}=await sql("INSERT INTO public.turmas(curso_id,nome,data_inicio,hora_inicio,inicio_em) VALUES ($1,'Turma B',current_date,'20:00',now()) RETURNING id",[c2.id])
    await sql('SET LOCAL ROLE service_role')
    const material="INSERT INTO public.curso_materiais(curso_id,aula_id,titulo,tipo,url_externa) VALUES ($1,$2,'Material ACL','link','https://example.invalid/material')"
    const encontro="INSERT INTO public.turma_encontros(turma_id,aula_id,titulo,inicio_em) VALUES ($1,$2,'Encontro ACL',now())"
    await sql(material,[c1.id,a.id])
    await sql(encontro,[t1.id,a.id])
    for(const [consulta,params] of [[material,[c2.id,a.id]],[encontro,[t2.id,a.id]]]) {
      await sql('SAVEPOINT vinculo_invalido')
      await assert.rejects(sql(consulta,params),{code:'23514'})
      await sql('ROLLBACK TO SAVEPOINT vinculo_invalido')
      await sql('RELEASE SAVEPOINT vinculo_invalido')
    }
    console.log('OK trigger academico: materiais e encontros validos e negativas 23514 sob service_role')
  } finally { await sql('ROLLBACK') }
  await verificarNotificacoes()
  await auditarExecutor()
  await praticarAcl(client,tabelasAdicionais)
  console.log('Contratos CRM, wrappers reais, ACLs, defaults e RLS validados.')
}
