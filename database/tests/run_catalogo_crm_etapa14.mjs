import {randomUUID} from 'node:crypto'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { recursosPostgresDescartavel } from './recursos_postgres_descartavel.mjs'
import { createHash,randomBytes } from 'node:crypto'
import { readFileSync, readdirSync, mkdtempSync, rmSync } from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {fileURLToPath} from 'node:url'
import { Client } from 'pg'
import { avaliarIndices, prepararIndices } from './indices_catalogo_crm_etapa14.mjs'
import { homologarContratos } from './contratos_catalogo_crm_etapa14.mjs'

import {catalogo,criterios,entradasAcl,valorComparavel,comparar} from '../admin/etapa15/comparar-catalogo.mjs'

const nome = valor => '"' + valor.replaceAll('"','""') + '"'
const objeto = (schema, id) => nome(schema)+'.'+nome(id)
const papel = valor => valor ? nome(valor) : 'PUBLIC'
const relacao = r => objeto(r.nspname,r.relname)
const schema = "n.nspname in ('public','magika_private')"
const letras = {r:'SELECT',a:'INSERT',w:'UPDATE',d:'DELETE',D:'TRUNCATE',x:'REFERENCES',t:'TRIGGER',
  m:'MAINTAIN',X:'EXECUTE',U:'USAGE',C:'CREATE'}
const tipoDefault = {r:'TABLES',S:'SEQUENCES',f:'FUNCTIONS'}

function grants(acl, prefixo, alvo) {
  return entradasAcl(acl).flatMap(({destino,direitos}) => direitos
    ? [prefixo+' GRANT '+[...direitos].map(direito => {
      assert.ok(letras[direito], direito)
      return letras[direito]
    }).join(', ')+' ON '+alvo+' TO '+papel(destino)]
    : [])
}

function aclObjeto(acl, owner, alvo) {
  if (!acl) return []
  return [
    'SET ROLE '+nome(owner),
    'REVOKE ALL ON '+alvo+' FROM PUBLIC, '+nome(owner),
    ...grants(acl,'',alvo),
    'RESET ROLE'
  ]
}

function docker(args, input) {
  const r = spawnSync('docker',args,{input,encoding:'utf8',timeout:30000})
  if (r.status !== 0) throw Error(r.stderr || r.error?.message)
  return r.stdout.trim()
}

async function restaurar(client) {
  const executar = instrucoes => client.query(instrucoes.join(';\n')+';')
  await executar([
    'CREATE ROLE anon NOLOGIN',
    'CREATE ROLE authenticated NOLOGIN',
    'CREATE ROLE service_role NOLOGIN BYPASSRLS',
    'CREATE ROLE supabase_admin NOLOGIN',
    'CREATE SCHEMA auth',
    'CREATE TABLE auth.users (id uuid PRIMARY KEY, email text)',
    'CREATE TABLE auth.sessions (id uuid PRIMARY KEY, user_id uuid REFERENCES auth.users, created_at timestamptz, updated_at timestamptz, not_after timestamptz, aal text)',
    `CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE SET search_path = '' AS $$
      SELECT (nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid $$`,
    'GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role',
    'CREATE SCHEMA extensions',
    'CREATE SCHEMA magika_private',
    'SET check_function_bodies = off'
  ])

  for (const r of catalogo.relations.filter(r => r.relkind === 'r')) {
    const colunas = catalogo.columns.filter(c => relacao(c) === relacao(r)).sort((a,b)=>a.attnum-b.attnum)
    const definicoes = colunas.map(c => {
      assert.ok(!c.attidentity && !c.attgenerated && !c.acl,'Coluna requer DDL adicional')
      return nome(c.attname)+' '+c.tipo+(c.default_expr ? ' DEFAULT '+c.default_expr : '')+
        (c.attnotnull ? ' NOT NULL' : '')
    })
    await client.query('CREATE TABLE '+relacao(r)+' ('+definicoes.join(', ')+')')
  }
  for (const f of catalogo.functions) await client.query(f.definition)
  await client.query('SET check_function_bodies = on')

  for (const c of [...catalogo.constraints].sort((a,b) => Number(a.definition.startsWith('FOREIGN KEY')) -
    Number(b.definition.startsWith('FOREIGN KEY')))) {
    await client.query('ALTER TABLE '+relacao(c)+' ADD CONSTRAINT '+nome(c.conname)+' '+c.definition)
  }
  for (const i of catalogo.indexes) {
    const existe = await client.query('SELECT to_regclass($1) AS indice',[objeto(i.schemaname,i.indexname)])
    if (!existe.rows[0].indice) await client.query(i.indexdef)
  }
  let views = catalogo.relations.filter(r => r.relkind === 'v')
  while (views.length) {
    const faltantes = []
    for (const v of views) {
      try {
        await client.query('CREATE VIEW '+relacao(v)+(v.reloptions ? ' WITH ('+v.reloptions.join(',')+')' : '')+' AS '+v.viewdef)
      } catch (erro) {
        if (erro.code !== '42P01') throw erro
        faltantes.push(v)
      }
    }
    assert.ok(faltantes.length < views.length,'Dependências de views ausentes: '+faltantes.map(relacao).join(', '))
    views = faltantes
  }
  for (const f of catalogo.functions) {
    try { await client.query(f.definition) } catch (erro) {
      throw new Error('Dependencia de '+objeto(f.nspname,f.proname)+': '+erro.message,{cause:erro})
    }
  }
  assert.deepEqual(catalogo.policies,[],'Restaurar políticas antes de continuar')
  for (const r of catalogo.relations) {
    if (r.relrowsecurity) await client.query('ALTER TABLE '+relacao(r)+' ENABLE ROW LEVEL SECURITY')
    if (r.relforcerowsecurity) await client.query('ALTER TABLE '+relacao(r)+' FORCE ROW LEVEL SECURITY')
    await executar(aclObjeto(r.acl,r.owner,'TABLE '+relacao(r)))
  }
  for (const t of catalogo.triggers) {
    await client.query(t.definition)
    assert.equal(t.tgenabled,'O')
  }
  for (const f of catalogo.functions) {
    await executar(aclObjeto(f.acl,f.owner,'FUNCTION '+objeto(f.nspname,f.proname)+'('+f.args+')'))
  }
  for (const s of catalogo.schemas) await executar(aclObjeto(s.acl,s.owner,'SCHEMA '+nome(s.nspname)))
  for (const d of catalogo.defaults) {
    const prefixo = 'ALTER DEFAULT PRIVILEGES FOR ROLE '+nome(d.owner)+' IN SCHEMA '+nome(d.nspname)
    await executar(grants(d.acl,prefixo,tipoDefault[d.defaclobjtype]))
  }
}

// Restricoes persistem entre conexoes somente dentro do container descartavel.
// Snapshot de catálogo e ACL efetiva, sem dados pessoais.
async function snapshotSeguranca(client) {
  const estado={}
  for(const [tipo,[consulta,chave]] of Object.entries(criterios)) {
    const {rows}=await client.query(consulta)
    estado[tipo]=rows.map(r=>Object.fromEntries(Object.entries(r).map(([k,v])=>[k,valorComparavel(k,v)])))
      .sort((a,b)=>JSON.stringify(chave.map(k=>a[k])).localeCompare(JSON.stringify(chave.map(k=>b[k]))))
  }
  const consultas={
    papeis:"SELECT rolname,rolcanlogin,rolsuper,rolinherit,rolcreatedb,rolcreaterole,rolreplication,rolbypassrls FROM pg_roles ORDER BY rolname",
    membros:"SELECT pg_get_userbyid(roleid) papel,pg_get_userbyid(member) membro,pg_get_userbyid(grantor) origem,admin_option,inherit_option,set_option FROM pg_auth_members ORDER BY 1,2,3",
    tabelas:`SELECT r.rolname,n.nspname,c.relname,p.priv,has_table_privilege(r.oid,c.oid,p.priv) permitido FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p(priv) WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','v') ORDER BY 1,2,3,4`,
    funcoes:`SELECT r.rolname,n.nspname,p.proname,oidvectortypes(p.proargtypes) args,has_function_privilege(r.oid,p.oid,'EXECUTE') permitido FROM pg_roles r CROSS JOIN pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','magika_private') ORDER BY 1,2,3,4`,
    schemasEfetivos:`SELECT r.rolname,n.nspname,p.priv,has_schema_privilege(r.oid,n.oid,p.priv) permitido FROM pg_roles r CROSS JOIN pg_namespace n CROSS JOIN unnest(ARRAY['USAGE','CREATE']) p(priv) WHERE n.nspname IN ('public','magika_private') ORDER BY 1,2,3`,
    colunasEfetivas:`SELECT r.rolname,n.nspname,c.relname,a.attname,p.priv,has_column_privilege(r.oid,c.oid,a.attnum,p.priv) permitido FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','REFERENCES']) p(priv) WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','v') AND a.attnum>0 AND NOT a.attisdropped ORDER BY 1,2,3,4,5`,
    politicasCompletas:"SELECT * FROM pg_policies WHERE schemaname IN ('public','magika_private') ORDER BY schemaname,tablename,policyname"
  }
  for(const [tipo,consulta] of Object.entries(consultas)) estado[tipo]=(await client.query(consulta)).rows
  return estado
}
function compararReversaoSeguranca(antes,depois) {
  const representacao=[]
  for(const tipo of Object.keys(antes)) {
    if(!['functions','columns','relations','schemas'].includes(tipo)) {
      assert.deepEqual(depois[tipo],antes[tipo],'Divergencia apos reversao: '+tipo)
      continue
    }
    assert.equal(depois[tipo].length,antes[tipo].length,tipo)
    for(let i=0;i<antes[tipo].length;i++) {
      const {acl:a,...x}=antes[tipo][i],{acl:b,...y}=depois[tipo][i]
      assert.deepEqual(y,x,'Divergencia estrutural: '+tipo)
      if(JSON.stringify(a)!==JSON.stringify(b)) {
        // Aceitar exclusivamente ACL nula materializada com o default original.
        const defaultFuncao=tipo==='functions' && x.nspname==='magika_private' && a===null &&
          Array.isArray(b) && b.length===2 &&
          b.some(v=>v.destino===''&&v.direitos==='X'&&v.origem===x.owner) &&
          b.some(v=>v.destino===x.owner&&v.direitos==='X'&&v.origem===x.owner)
        const colunaVazia=tipo==='columns' && a===null && Array.isArray(b) && b.length===0
        assert.ok(defaultFuncao||colunaVazia,'ACL residual inesperada: '+JSON.stringify({tipo,x,a,b}))
        representacao.push({tipo,objeto:x.proname||x.relname,coluna:x.attname,antes:a,depois:b})
      }
    }
  }
  console.log('Reversao funcional e estrutural aprovada; diferencas de representacao ACL:',JSON.stringify(representacao))
}
// Reversao pos-operacao: preservar revisoes independentes e dados de fixtures.
const chavesSnapshot={
  ...Object.fromEntries(Object.entries(criterios).map(([k,v])=>[k,v[1]])),
  papeis:['rolname'],membros:['papel','membro','origem'],
  tabelas:['rolname','nspname','relname','priv'],
  funcoes:['rolname','nspname','proname','args'],
  schemasEfetivos:['rolname','nspname','priv'],
  colunasEfetivas:['rolname','nspname','relname','attname','priv'],
  politicasCompletas:['schemaname','tablename','policyname']
}
function esperadoAposUso(base,aplicado,uso) {
  const esperado={}
  for(const tipo of Object.keys(base)) {
    const chave=r=>JSON.stringify(chavesSnapshot[tipo].map(k=>r[k]))
    const mapa=rows=>new Map(rows.map(r=>[chave(r),r]))
    const a=mapa(base[tipo]),b=mapa(aplicado[tipo]),c=mapa(uso[tipo])
    for(const k of new Set([...a.keys(),...b.keys()])) {
      if(JSON.stringify(a.get(k))===JSON.stringify(b.get(k))) continue
      assert.deepEqual(c.get(k),b.get(k),'Revisao independente sobre objeto de seguranca: '+tipo+' '+k)
      if(a.has(k)) c.set(k,a.get(k))
      else c.delete(k)
    }
    // Papéis introduzidos exclusivamente pela aplicação também desaparecem
    // das ACLs efetivas de objetos criados posteriormente pelas revisões.
    const papeisOriginais=new Set(base.papeis.map(r=>r.rolname))
    const papeisTemporarios=new Set(aplicado.papeis.map(r=>r.rolname).filter(n=>!papeisOriginais.has(n)))
    for(const [k,r] of c) {
      if(papeisTemporarios.has(r.rolname)) {
        assert.equal(r.permitido,false,'Permissao adicional do papel temporario em objeto novo: '+tipo+' '+k)
        c.delete(k)
      }
    }
    // A ordem e a comparacao serao normalizadas por chave.
    esperado[tipo]=[...c.values()].sort((x,y)=>chave(x).localeCompare(chave(y)))
  }
  return esperado
}
function ordenarSnapshot(estado) {
  return Object.fromEntries(Object.entries(estado).map(([tipo,rows])=>{
    const chave=r=>JSON.stringify(chavesSnapshot[tipo].map(k=>r[k]))
    return [tipo,[...rows].sort((a,b)=>chave(a).localeCompare(chave(b)))]
  }))
}
async function snapshotDadosSinteticos(client) {
  const {rows}=await client.query("SELECT n.nspname,c.relname FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','magika_private','auth') AND c.relkind='r' ORDER BY 1,2")
  const resultado={}
  for(const r of rows) {
    const alvo=objeto(r.nspname,r.relname)
    const {rows:[v]}=await client.query("SELECT count(*)::text AS total,md5(coalesce(string_agg(to_jsonb(t)::text,E'\\n' ORDER BY to_jsonb(t)::text),'')) AS digest FROM "+alvo+" t")
    resultado[alvo]=v
  }
  return resultado
}
async function ensaiarScriptsSeguranca(client,psql,connectionString) {
  const lerScript=n=>readFileSync(new URL('../admin/etapa15/candidata-seguranca-'+n+'.sql',import.meta.url),'utf8')
  const aplicar=lerScript('aplicar'),reverter=lerScript('reverter')
  const antes=await snapshotSeguranca(client)
  assert.match(aplicar,/COMMIT;\s*$/)
  assert.throws(()=>psql(aplicar.replace(/COMMIT;\s*$/, 'SELECT 1/0;\nCOMMIT;')), /division by zero/)
  assert.deepEqual(await snapshotSeguranca(client),antes,'Rollback transacional nao restaurou o catalogo')
  console.log('OK rollback transacional integral do SQL candidato')
  psql(aplicar)
  const aplicado=await snapshotSeguranca(client)
  assert.notDeepEqual(aplicado,antes)
  // Reversao antes dos contratos: estes aplicam revisoes comerciais independentes.
  psql(reverter)
  compararReversaoSeguranca(antes,await snapshotSeguranca(client))
  const baseReaplicacao=await snapshotSeguranca(client)
  psql(aplicar)
  const segundaAplicacao=await snapshotSeguranca(client)
  await homologarContratos(client,connectionString,psql,{executorAplicado:true})
  console.log('OK contratos funcionais com SQL candidato aplicado por COMMIT')
  const uso=await snapshotSeguranca(client)
  const dadosAntes=await snapshotDadosSinteticos(client)
  const esperado=esperadoAposUso(baseReaplicacao,segundaAplicacao,uso)
  psql(reverter)
  compararReversaoSeguranca(ordenarSnapshot(esperado),ordenarSnapshot(await snapshotSeguranca(client)))
  assert.deepEqual(await snapshotDadosSinteticos(client),dadosAntes,'Reversao alterou registros sinteticos')
  console.log('OK reversao pos-contratos CRM: revisoes independentes e registros preservados')
}

async function aplicarAclCombinada(client, psql, database) {
  assert.match(database, /^magika_concorrencia_[a-f0-9]{10}$/)
  const {rows:[identidade]} = await client.query('SELECT current_database() AS banco, current_user AS papel')
  assert.deepEqual(identidade,{banco:database,papel:'postgres'})
  const {rows:tabelas} = await client.query(`SELECT c.oid::regclass::text AS alvo FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','p')
    AND has_table_privilege('service_role',c.oid,'TRUNCATE') ORDER BY 1`)
  assert.equal(tabelas.length,18)
  const arquivos = ['ensaio-revogacao-truncate','ensaio-revogacao-execute-privado']
  const scripts = arquivos.map(n => readFileSync(new URL('../admin/etapa15/'+n+'.sql',import.meta.url),'utf8'))
  // Reutiliza exatamente os ensaios aprovados, sem alterar seus arquivos ou a base remota.
  for (const script of scripts) {
    assert.match(script,/ROLLBACK;\s*$/)
    psql(script.replace(/ROLLBACK;\s*$/, 'COMMIT;'))
  }
  // DELETE: mesma lista de 18 tabelas, com comparacao integral dos demais direitos.
  const deleteAntes = await client.query(`SELECT c.oid::regclass::text AS alvo FROM pg_class c
    JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('public','magika_private') AND c.relkind IN ('r','p')
    AND has_table_privilege('service_role',c.oid,'DELETE') ORDER BY 1`)
  assert.deepEqual(deleteAntes.rows,tabelas)
  const scriptDelete = scripts[0].replaceAll('TRUNCATE','DELETE')
    .replaceAll("ARRAY['SELECT','INSERT','UPDATE','DELETE','DELETE','REFERENCES','TRIGGER']",
      "ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']")
  assert.ok(scriptDelete.includes("ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']"))
  psql(scriptDelete.replace(/ROLLBACK;\s*$/, 'COMMIT;'))
  const assinaturas = [...scripts[1].matchAll(/'(magika_private\.[^']+\([^']*\))'/g)].map(m=>m[1])
  assert.equal(new Set(assinaturas).size,9)
  const verificar = async () => {
    for (const {alvo} of tabelas) {
      const {rows:[r]} = await client.query("SELECT has_table_privilege('service_role',$1,'TRUNCATE') AS permitido",[alvo])
      assert.equal(r.permitido,false,'TRUNCATE voltou: '+alvo)
      const {rows:[d]} = await client.query("SELECT has_table_privilege('service_role',$1,'DELETE') AS permitido",[alvo])
      assert.equal(d.permitido,false,'DELETE voltou: '+alvo)
    }
    for (const assinatura of assinaturas) {
      const {rows:[r]} = await client.query("SELECT has_function_privilege('anon',$1,'EXECUTE') AS permitido",[assinatura])
      assert.equal(r.permitido,false,'EXECUTE anon voltou: '+assinatura)
    }
    console.log('ACL combinada vigente: 18 TRUNCATE, 18 DELETE e 9 EXECUTE anon bloqueados')
  }
  await verificar()
  return verificar
}

const container = 'magika-catalogo-'+randomBytes(5).toString('hex')
const database = 'magika_concorrencia_'+randomBytes(5).toString('hex')
const recursos = recursosPostgresDescartavel(docker,container)
let client
let erroPrincipal
try {
  recursos.iniciar(['-p','127.0.0.1::5432'])
  for (let i=0;;i++) {
    try { docker(['exec',container,'pg_isready','-h','127.0.0.1','-U','postgres']); break }
    catch (erro) { if (i===40) throw erro; await new Promise(resolve=>setTimeout(resolve,250)) }
  }
  docker(['exec',container,'createdb','-U','postgres',database])
  const port = docker(['port',container,'5432/tcp']).split(':').pop()
  const connectionString = 'postgresql://postgres@127.0.0.1:'+port+'/'+database
  client = new Client({connectionString,statement_timeout:30000})
  await client.connect()
  await restaurar(client)
  if (process.argv[2] !== '--integracao-whatsapp-lab') await comparar(client)
  if (['--ensaiar-administrador-restrito','--ensaiar-candidato-operacoes-administrativas'].includes(process.argv[2])) {
    const administrativo=process.argv[2] === '--ensaiar-candidato-operacoes-administrativas'
    // Container novo, sem revisoes comerciais. Superusuario apenas prepara e observa.
    const admin='magika_admin_laboratorio'
    await client.query('CREATE ROLE '+admin+' LOGIN INHERIT NOSUPERUSER CREATEDB CREATEROLE REPLICATION BYPASSRLS')
    await client.query('GRANT anon,authenticated,service_role,pg_read_all_data TO '+admin+' WITH ADMIN OPTION')
    await client.query('GRANT CREATE,USAGE ON SCHEMA public,magika_private TO '+admin)
    for(const r of catalogo.relations) await client.query('ALTER '+(r.relkind==='v'?'VIEW':'TABLE')+' '+relacao(r)+' OWNER TO '+admin)
    for(const f of catalogo.functions) await client.query('ALTER FUNCTION '+objeto(f.nspname,f.proname)+'('+f.args+') OWNER TO '+admin)
    for(const n of ['public','magika_private']) await client.query('ALTER SCHEMA '+nome(n)+' OWNER TO '+admin)
    const executar=input=>docker(['exec','-i',container,'psql','-U',admin,'-XAtq','-d',database,'-v','ON_ERROR_STOP=1','-f','-'],input)
    assert.match(executar('SELECT current_user,session_user,rolsuper FROM pg_roles WHERE rolname=current_user;'),/magika_admin_laboratorio\|magika_admin_laboratorio\|f/)
    const antes=await snapshotSeguranca(client)
    // Gerar os candidatos reais offline e adaptar somente as identidades do laboratorio.
    const dir=mkdtempSync(join(tmpdir(),'magika-sql-gerado-'))
    let aplicar,reverter
    try {
      const gerador=new URL('../admin/etapa15/gerar-sql-implantacao.mjs',import.meta.url)
      const gerado=spawnSync(process.execPath,[fileURLToPath(gerador),dir],{encoding:'utf8',timeout:30000})
      assert.equal(gerado.status,0,gerado.stderr)
      assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
      const adaptar=n=>{
        let sql=readFileSync(join(dir,n+'.sql'),'utf8')
        const bloqueio=" RAISE EXCEPTION 'CANDIDATO BLOQUEADO: validacao externa do projeto e autorizacao ainda nao implementadas';"
        assert.equal(sql.split(bloqueio).length,2)
        // A copia em memoria continua restrita ao banco aleatorio e ao login do laboratorio.
        sql=sql.replace(bloqueio,()=> " IF current_database() <> '"+database+"' THEN RAISE EXCEPTION 'Somente banco descartavel deste ensaio'; END IF;")
          .replaceAll("current_database() <> 'postgres'","current_database() <> '"+database+"'")
          .replaceAll("current_user <> 'postgres'","current_user <> '"+admin+"'")
          .replaceAll("session_user <> 'postgres'","session_user <> '"+admin+"'")
          .replaceAll('TO postgres WITH ADMIN FALSE','TO '+admin+' WITH ADMIN FALSE')
          .replaceAll('FROM postgres GRANTED BY postgres','FROM '+admin+' GRANTED BY '+admin)
          .replaceAll('GRANTED BY postgres','GRANTED BY '+admin)
          .replaceAll('OWNER TO postgres;','OWNER TO '+admin+';')
        assert.ok(sql.includes("current_database() <> '"+database+"'"))
        assert.ok(sql.includes("session_user <> '"+admin+"'"))
        return sql
      }
      aplicar=adaptar('aplicar');reverter=adaptar('reverter')
    }finally{rmSync(dir,{recursive:true,force:true})}
    console.log('OK candidatos gerados offline; copias em memoria restritas ao laboratorio')
    executar(aplicar)
    const {rows:associacoes}=await client.query("SELECT pg_get_userbyid(grantor) AS origem,admin_option,inherit_option,set_option FROM pg_auth_members WHERE roleid='magika_executor_notificacoes'::regrole AND member=$1::regrole",[admin])
    assert.equal(associacoes.length,1)
    assert.equal(associacoes[0].admin_option,true)
    assert.equal(associacoes[0].inherit_option,false)
    assert.equal(associacoes[0].set_option,false)
    assert.notEqual(associacoes[0].origem,admin)
    const {rows:[estado]}=await client.query("SELECT pg_get_userbyid(proowner) AS dono,prosecdef FROM pg_proc WHERE oid='public.gerar_notificacoes_automaticas()'::regprocedure")
    assert.deepEqual(estado,{dono:'magika_executor_notificacoes',prosecdef:true})
    executar(reverter)
    compararReversaoSeguranca(antes,await snapshotSeguranca(client))
    console.log('OK aplicacao e reversao por administrador nao-superusuario com login proprio')
    // Variante integral apenas em memoria, com destino e login sinteticos fixados no guard.
    const {bloqueio}=await import('../admin/etapa15/gerar-pacote-operacional.mjs')
    const {gerarCandidatoBlocoB}=await import('../admin/etapa15/gerar-candidato-bloco-b.mjs')
    const pacote=administrativo
      ?(await import('../admin/etapa15/gerar-candidato-operacoes-administrativas.mjs')).gerarCandidatoOperacoesAdministrativas()
      :gerarCandidatoBlocoB()
    const totalEtapas=administrativo?55:53
    assert.equal(pacote.manifesto.etapas.length,totalEtapas)
    console.log('SHA-256 candidato bloqueado: '+pacote.manifesto.sha256)
    assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
    assert.equal(pacote.sql.split(bloqueio).length,2)
    const guard="DO $$ BEGIN IF current_database() <> '"+database+"' OR current_user <> '"+admin+
      "' OR session_user <> '"+admin+"' OR (SELECT rolsuper FROM pg_roles WHERE rolname=current_user) THEN RAISE EXCEPTION 'Somente administrador descartavel'; END IF; END $$;"
    await client.query('CREATE ROLE authenticator NOLOGIN NOINHERIT; CREATE ROLE supabase_auth_admin NOLOGIN NOINHERIT')
    await client.query('CREATE ROLE magika_integracao_api NOLOGIN NOINHERIT NOSUPERUSER NOBYPASSRLS NOCREATEROLE NOCREATEDB')
    await client.query('GRANT magika_integracao_api TO '+admin+' WITH ADMIN TRUE, INHERIT FALSE, SET TRUE')
    await client.query('GRANT USAGE ON SCHEMA auth TO '+admin+' WITH GRANT OPTION; GRANT EXECUTE ON FUNCTION auth.uid() TO '+admin+' WITH GRANT OPTION; GRANT REFERENCES ON auth.users TO '+admin)
    await client.query('GRANT CREATE ON DATABASE '+nome(database)+' TO '+admin)
    const integral=pacote.sql.replace(bloqueio,()=>guard)
      .replaceAll("session_user <> 'postgres'","session_user <> '"+admin+"'")
      .replaceAll("current_user <> 'postgres'","current_user <> '"+admin+"'")
    const primeiraTransferencia='alter function integracao_privada.custom_access_token_hook(jsonb) owner to magika_integracao_api;'
    const ultimaTransferencia='alter function integracao_privada.identidade_crm() owner to magika_integracao_api;'
    assert.equal(integral.split(primeiraTransferencia).length,2)
    assert.equal(integral.split(ultimaTransferencia).length,2)
    const delegada=integral.replace(primeiraTransferencia,'GRANT CREATE ON SCHEMA integracao_privada, public TO magika_integracao_api;\n'+primeiraTransferencia)
      .replace(ultimaTransferencia,ultimaTransferencia+'\nREVOKE CREATE ON SCHEMA integracao_privada, public FROM magika_integracao_api;')
    assert.throws(()=>executar(pacote.sql),/PACOTE OPERACIONAL BLOQUEADO/)
    const antesIntegral=await snapshotSeguranca(client)
    assert.throws(()=>executar(delegada.replace(/COMMIT;\s*$/,'SELECT 1/0;\nCOMMIT;')),/division by zero/)
    assert.deepEqual(await snapshotSeguranca(client),antesIntegral)
    executar(delegada)
    if(administrativo){
      const {rows:[adm]}=await client.query(`SELECT c.relrowsecurity AS rls,
       has_table_privilege('authenticated',c.oid,'SELECT,INSERT,UPDATE,DELETE') AS acesso,
       has_function_privilege('authenticated','public.crm_executar_operacao_administrativa(text,uuid,text)','EXECUTE') AS executar,
       has_function_privilege('anon','public.crm_executar_operacao_administrativa(text,uuid,text)','EXECUTE') AS anonimo,
       has_function_privilege('authenticated','magika_private.processar_pagamento_de_matricula(public.pagamentos)','EXECUTE') AS interno
       FROM pg_class c WHERE c.oid='magika_private.auditoria_operacoes_administrativas'::regclass`)
      assert.deepEqual(adm,{rls:true,acesso:false,executar:true,anonimo:false,interno:false})
    }
    const {rows:[tentativas]}=await client.query(`SELECT relrowsecurity AS rls,
      has_table_privilege('authenticated',oid,'SELECT,INSERT,UPDATE,DELETE') AS acesso,
      has_table_privilege('service_role',oid,'SELECT,INSERT,UPDATE,DELETE') AS servico
      FROM pg_class WHERE oid='magika_private.tentativas_notificacao'::regclass`)
    assert.deepEqual(tentativas,{rls:true,acesso:false,servico:false})
    // Verificar ACL efetiva, inclusive grants de coluna e funcao trigger.
    const papeis=['anon','authenticated','service_role','magika_integracao','magika_integracao_api','magika_simulador']
    for(const papel of papeis){
      const {rows:[acl]}=await client.query(`SELECT
        has_table_privilege($1,'magika_private.tentativas_notificacao','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN') AS tabela,
        has_any_column_privilege($1,'magika_private.tentativas_notificacao','SELECT,INSERT,UPDATE,REFERENCES') AS coluna,
        has_function_privilege($1,'magika_private.registrar_tentativa_notificacao()','EXECUTE') AS funcao`,[papel])
      assert.deepEqual(acl,{tabela:false,coluna:false,funcao:false},papel)
    }
    const {rows:[def]}=await client.query(`SELECT
      pg_get_userbyid(c.relowner) AS dono_tabela,pg_get_userbyid(p.proowner) AS dono_funcao,
      p.prosecdef AS definidor,p.proconfig AS configuracao,
      EXISTS(SELECT 1 FROM pg_trigger t WHERE t.tgrelid='public.notificacoes'::regclass
        AND t.tgfoid=p.oid AND NOT t.tgisinternal AND t.tgenabled='O') AS trigger_ativo
      FROM pg_class c CROSS JOIN pg_proc p WHERE c.oid='magika_private.tentativas_notificacao'::regclass
      AND p.oid='magika_private.registrar_tentativa_notificacao()'::regprocedure`)
    assert.deepEqual(def,{dono_tabela:admin,dono_funcao:admin,definidor:true,configuracao:['search_path=""'],trigger_ativo:true})
    console.log('OK historico privado: proprietarios, RLS, ACL de tabela/coluna e EXECUTE restritos')

    await client.query('REVOKE magika_integracao_api FROM '+admin)
    assert.equal(executar("SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid='public.executar_rpc_worker_operacional(text,jsonb,uuid)'::regprocedure;"),admin)
    const {rows:[delegacao]}=await client.query(`SELECT
      pg_has_role($1,'magika_integracao_api','SET') AS membro,
      has_schema_privilege('magika_integracao_api','public','CREATE') AS publico,
      has_schema_privilege('magika_integracao_api','integracao_privada','CREATE') AS privado`,[admin])
    assert.deepEqual(delegacao,{membro:false,publico:false,privado:false})
    assert.equal(executar("SELECT has_function_privilege('authenticated','magika_private.motivo_obsolescencia_notificacao(public.notificacoes)','EXECUTE');"),'f')
    const posCommit=await snapshotSeguranca(client)
    assert.throws(()=>executar(pacote.reversao),/Reversao pos-COMMIT bloqueada/)
    assert.deepEqual(await snapshotSeguranca(client),posCommit)
    console.log('OK C4: candidato de '+totalEtapas+' etapas bloqueia reversao pos-COMMIT e preserva permissoes')
    const ids=Array.from({length:3},()=>randomUUID())
    await client.query('insert into auth.users(id) select unnest($1::uuid[])',[ids])
    await client.query("insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo) values($1,\'operador\',true),($2,\'administrador\',true),($3,\'operador\',true)",ids)
    const condicional=spawnSync(process.execPath,['--test','test/concorrenciaAdministrativaEtapa14.test.js'],{
      stdio:'inherit',timeout:35000,env:{...process.env,MAGIKA_CONCORRENCIA_DATABASE_URL:connectionString,
      MAGIKA_CONCORRENCIA_DESCARTAVEL:'SIM',MAGIKA_FIXTURE_ADMIN_A:ids[0],MAGIKA_FIXTURE_ADMIN_B:ids[1],MAGIKA_FIXTURE_OPERADOR:ids[2]}})
    if(condicional.error)throw condicional.error
    assert.equal(condicional.status,0)
    console.log('OK aplicacao integral de '+totalEtapas+' etapas, concorrencia administrativa e rollback sem superusuario')
    console.log('SHA-256 da variante efemera de laboratorio: '+createHash('sha256').update(delegada).digest('hex'))
  } else if (process.argv[2] === '--ensaiar-pacote-crm') {
    assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
    assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
    const psql=(input,args=[])=>docker(['exec','-i',container,'psql','-U','postgres','-XAtq','-d',database,'-v','ON_ERROR_STOP=1',...args,'-f','-'],input)
    const {gerarPacote,bloqueio}=await import('../admin/etapa15/gerar-pacote-operacional.mjs')
    const pacote=gerarPacote()
    const guard="DO $lab$ BEGIN IF current_database() <> '"+database+"' OR current_user <> 'postgres' OR session_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $lab$;"
    assert.equal(pacote.sql.split(bloqueio).length,2)
    psql(readFileSync(new URL('../admin/etapa15/candidata-seguranca-aplicar.sql',import.meta.url),'utf8'))
    psql(pacote.sql.replace(bloqueio,()=>guard))
    const {verificarContratosWorkers}=await import('./contratos_workers_etapa15.mjs')
    await verificarContratosWorkers(client,{modo:'candidato'})
    await homologarContratos(client,connectionString,psql,{executorAplicado:true,tabelasAdicionais:['public.participantes_criacao_grupo_whatsapp','public.investigacoes_criacao_whatsapp']})
    await verificarContratosWorkers(client,{modo:'candidato'})
    const {homologarRpcAppsmith}=await import('./autorizacao_appsmith_etapa15.mjs')
    await homologarRpcAppsmith(client,process.argv[3])
    console.log('OK composicao pacote operacional, seguranca e contratos CRM')
  } else if (process.argv[2] === '--preflight-workers-base') {
    const { verificarContratosWorkers } = await import('./contratos_workers_etapa15.mjs')
    await verificarContratosWorkers(client, { modo: 'base' })
    const {inventariarPreflight,avaliarPreflight}=await import('../admin/etapa15/inventario-preflight-pos-h1.mjs')
    await client.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY')
    try {
      const leitura=await inventariarPreflight(client)
      assert.ok(leitura.inventario.objetos.length>0)
      assert.ok(Array.isArray(leitura.inventario.politicas))
      const resultado=avaliarPreflight(leitura,{migrations:[],candidatas:[],hashes:{}})
      assert.equal(resultado.autorizado,false)
      assert.equal(resultado.resultado,'BLOQUEADO')
      console.log('OK inventário suplementar somente leitura na base descartável sem referência aprovada')
    } finally {await client.query('ROLLBACK')}
    console.log('Preflight: nove contratos ausentes, como esperado na base oficial; não representa aprovação operacional.')
  } else if (['--ensaiar-workers-candidato','--ensaiar-acl-base','--concorrencia-renovacao','--concorrencia-compensacao','--concorrencia-correlacao'].includes(process.argv[2])) {
    const psql = (input,args=[]) => docker(['exec','-i',container,'psql','-U','postgres','-XAtq','-d',database,
      '-v','ON_ERROR_STOP=1',...args,'-f','-'],input)
    const { ensaiarCandidato, ensaiarAcl } = await import('./ensaiar_candidato_workers_etapa15.mjs')
    if (process.argv[2] === '--ensaiar-acl-base') {
      await ensaiarAcl(psql,()=>comparar(client))
      await ensaiarScriptsSeguranca(client,psql,connectionString)
      console.log('Contratos CRM executados sob ACL combinada no laboratorio descartavel.')
    } else if (process.argv[2] === '--ensaiar-workers-candidato') {
      // Aplicar o SQL independente, incluindo executor dedicado, antes das
      // migrations e das operacoes dos workers; reverter somente a seguranca.
      const lerScript=n=>readFileSync(new URL('../admin/etapa15/candidata-seguranca-'+n+'.sql',import.meta.url),'utf8')
      const base=await snapshotSeguranca(client)
      psql(lerScript('aplicar'))
      const aplicado=await snapshotSeguranca(client)
      await ensaiarCandidato({client,connectionString,psql,container,database,modo:process.argv[2].slice(2)})
      const uso=await snapshotSeguranca(client)
      const dados=await snapshotDadosSinteticos(client)
      // Falhar se migrations alterarem os objetos de seguranca em conflito.
      const esperado=esperadoAposUso(base,aplicado,uso)
      psql(lerScript('reverter'))
      compararReversaoSeguranca(ordenarSnapshot(esperado),ordenarSnapshot(await snapshotSeguranca(client)))
      assert.deepEqual(await snapshotDadosSinteticos(client),dados,'Reversao alterou registros dos workers')
      const {verificarContratosWorkers}=await import('./contratos_workers_etapa15.mjs')
      await verificarContratosWorkers(client,{modo:'candidato'})
      console.log('OK reversao pos-workers: migrations, contratos e registros preservados.')
    } else await ensaiarCandidato({client,connectionString,psql,container,database,modo:process.argv[2].slice(2)})
  } else if (['--integracao-identidade','--integracao-revogacao','--integracao-contratos','--integracao-composicao','--integracao-appsmith-runtime','--integracao-operacoes-administrativas','--integracao-whatsapp-lab'].includes(process.argv[2])) {
    const psql = input => docker(['exec','-i',container,'psql','-U','postgres','-XAtq','-d',database,
      '-v','ON_ERROR_STOP=1','-f','-'],input)
    const { ensaiarIntegracao } = await import('./ensaiar_integracao_etapa15.mjs')
    await ensaiarIntegracao({client,psql,container,database,connectionString,modo:process.argv[2].slice(2)})
  } else if (process.argv[2] === '--ensaiar-reversao-candidata') {
    if (!process.argv[3]) throw new Error('Informe o arquivo de evidência.')
    await client.end()
    client = undefined
    const { ensaiarReversaoCandidata } = await import('../admin/etapa15/ensaiar-reversao-candidata.mjs')
    ensaiarReversaoCandidata({docker,container,database,output:process.argv[3]})
  } else if (process.argv[2] === '--ensaiar-reversao') {
    if (!process.argv[3]) throw new Error('Informe o arquivo de saída do ensaio.')
    await client.end()
    client = undefined
    const { ensaiarReversao } = await import('../admin/etapa15/ensaiar-reversao.mjs')
    ensaiarReversao({ docker, container, database, output: process.argv[3] })
  } else {
  const psql = (input,args=[]) => docker(['exec','-i',container,'psql','-U','postgres','-XAtq','-d',database,
    '-v','ON_ERROR_STOP=1',...args],input)
  const tabelasAdicionais = []
  if (process.argv[2] === '--avaliar-migrations') {
    if (!process.argv[3]) throw new Error('Informe o arquivo de saída da avaliação.')
    await client.end()
    client = undefined
    const { avaliarMigrations } = await import('../admin/etapa15/avaliar-migrations.mjs')
    const selecionadas = await avaliarMigrations({
      Client, connectionString, database, nome, docker, container, output: process.argv[3],
    })
    for (const path of selecionadas) psql(readFileSync(new URL('../../'+path,import.meta.url),'utf8'))
    if (selecionadas.some(path=>path.includes('/20261120121000_'))) {
      tabelasAdicionais.push('public.participantes_criacao_grupo_whatsapp')
    }
    console.log('Sequência selecionada para os contratos CRM:', selecionadas)
    client = new Client({connectionString,statement_timeout:30000})
    await client.connect()
  }
  await homologarContratos(client,connectionString,psql,{tabelasAdicionais})
  const amostras = await prepararIndices(client)
  const {rows:[sessoes]} = await client.query("SELECT count(*)::int AS outras FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid()")
  assert.equal(sessoes.outras,0)
  await client.end()
  client = undefined
  const urlControle = new URL(connectionString)
  urlControle.pathname = '/postgres'
  const controle = new Client({connectionString:urlControle.href,statement_timeout:30000})
  await controle.connect()
  try {
    await avaliarIndices(amostras,async (modo,medir)=>{
      const clone = database+'_'+modo
      await controle.query('CREATE DATABASE '+nome(clone)+' TEMPLATE '+nome(database))
      const url = new URL(connectionString)
      url.pathname = '/'+clone
      const conexao = new Client({connectionString:url.href,statement_timeout:30000})
      try {
        await conexao.connect()
        return await medir(conexao)
      } finally {
        try { await conexao.end() } finally { await controle.query('DROP DATABASE '+nome(clone)) }
      }
    })
  } finally { await controle.end() }
  console.log('Sessoes do ensaio encerradas e clones de medicao removidos.')
  }
} catch (erro) {
  erroPrincipal = erro
  throw erro
} finally {
  const falhas = []
  try { await client?.end() } catch (erro) { falhas.push(erro) }
  try {
    recursos.limpar()
  } catch (erro) { falhas.push(erro) }
  if (falhas.length) {
    if (erroPrincipal) console.error('Falhas adicionais na limpeza:', falhas.map(e=>e.message))
    else throw new AggregateError(falhas,'Falha de limpeza do laboratório')
  }
}
