import assert from 'node:assert/strict'
import { spawn, spawnSync } from 'node:child_process'
import { createHash, randomBytes } from 'node:crypto'
import { once } from 'node:events'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { resolve, join } from 'node:path'
import { createInterface } from 'node:readline'
import { Client } from 'pg'

const container = 'magika-postgres-auditoria'
const banco = 'magika_adaptador_b178e92c'
const login = 'magika_login_etapa14'
const senha = randomBytes(32).toString('hex')
assert.equal(process.argv[2], '--aplicar')
assert.ok(process.argv[3], 'Informe a pasta de evidências e reversão.')
const dir = resolve(process.argv[3])
mkdirSync(dir, { recursive: true })
const hash = dados => createHash('sha256').update(dados).digest('hex')

function executar(cmd, args, input) {
  const r = spawnSync(cmd, args, { input, timeout: 30_000, windowsHide: true })
  if (r.status !== 0) throw new Error(String(r.stderr || r.error).replaceAll(senha,'[redigido]'))
  return r.stdout
}

const docker = (args, input) => executar('docker', args, input)
const sql = (consulta, destino = 'postgres') => docker(['exec','-i',container,'psql','-X','-qAt',
  '-v','ON_ERROR_STOP=1','-U','postgres','-d',destino],consulta).toString().trim()
const caminho = sql('show hba_file;')
assert.equal(caminho,'/var/lib/postgresql/data/pg_hba.conf')
assert.equal(docker(['exec',container,'stat','-c','%u:%g:%a:%F',caminho]).toString().trim(),'999:999:600:regular file')
const original = docker(['exec',container,'cat',caminho])
const originalHost = join(dir,'hba-original.conf')
writeFileSync(originalHost,original,{flag:'wx'})
const consultarRegras = () => sql("select json_agg(r order by rule_number) from (select rule_number,type,database,user_name,address,netmask,auth_method,error from pg_hba_file_rules) r;")
const regrasAntes = consultarRegras()
assert.ok(!JSON.parse(regrasAntes).some(r => r.user_name?.includes(login)),
  'Já existe política para o login delegado. Valide o HBA em vigor sem reaplicar.')
writeFileSync(join(dir,'regras-antes.json'),regrasAntes+'\n')
assert.equal(sql(`select count(*) from pg_roles where rolname='${login}';`),'0')
assert.equal(sql("select count(*) from pg_constraint where conname='integracao_bloqueada' and convalidated;",banco),'15')
assert.equal(sql("select to_regprocedure('integracao_privada.consultar_grupo_simulado(uuid,text)') is not null;",banco),'t')

const sessao = spawn('docker',['exec','-i',container,'psql','-X','-qAt','-v','ON_ERROR_STOP=1',
  '-U','postgres','-d','postgres'],{stdio:['pipe','pipe','inherit'],windowsHide:true})
const fimSessao = once(sessao,'exit')
const linhas = createInterface({input:sessao.stdout})[Symbol.asyncIterator]()
async function comandoAdministrativo(comando) {
  // O marcador diferencia resposta vazia de desconexão da sessão de recuperação.
  sessao.stdin.write(comando + "\nselect 'auditoria_pronta';\n")
  const resposta = []
  for (;;) {
    const {value,done} = await linhas.next()
    assert.ok(!done,'Sessão administrativa de recuperação encerrou.')
    if (value === 'auditoria_pronta') return resposta
    resposta.push(value)
  }
}

async function postgres(database, password = senha, options = '') {
  const cliente = new Client({host:'127.0.0.1',port:55432,database,user:login,password,options,
    connectionTimeoutMillis:3000,statement_timeout:3000})
  try {
    await cliente.connect()
    return (await cliente.query(`select host(inet_client_addr()) as origem,
      session_user=current_user and not (rolsuper or rolcreaterole or rolcreatedb or rolreplication or rolbypassrls)
        and not pg_has_role(current_user,'postgres','SET') and not pg_has_role(current_user,'magika_simulador','SET')
        and pg_has_role(current_user,'magika_simulador','USAGE') as papel_restrito,
      not has_table_privilege(current_user,'integracao_privada.grupos_simulados','SELECT,INSERT,UPDATE,DELETE') as tabela_privada
      from pg_roles where rolname=current_user`)).rows[0]
  } finally {
    await cliente.end()
  }
}

function instalar(arquivo) {
  const temporario = '/tmp/magika-etapa14-' + randomBytes(12).toString('hex')
  docker(['cp',arquivo,`${container}:${temporario}`])
  docker(['exec',container,'sh','-eu','-c',
    'alvo="$1"; fonte="$2"; trap \'rm -f -- "$fonte" "$alvo.magika-etapa14-staged"\' EXIT; install -o postgres -g postgres -m 600 -- "$fonte" "$alvo.magika-etapa14-staged"; mv -f -- "$alvo.magika-etapa14-staged" "$alvo"',
    'sh',caminho,temporario])
}

function recusarViaContainer(args, replicacao = false) {
  const r = spawnSync('docker',['exec',container,'psql','-X','-w',...args,'-c','select 1'],
    {encoding:'utf8',timeout:5000,windowsHide:true})
  assert.notEqual(r.status,0)
  assert.match(r.stderr,replicacao ? /pg_hba.conf rejects replication connection/ : /pg_hba.conf rejects connection/)
}

let alterado = false
let criado = false
try {
  assert.deepEqual(await comandoAdministrativo('select current_user,inet_client_addr() is null;'),['postgres|t'])
  sql(`begin; set local password_encryption='scram-sha-256';
    create role ${login} login noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls password '${senha}';
    grant magika_simulador to ${login} with inherit true,set false,admin false; commit;`)
  criado = true
  const {origem} = await postgres(banco)
  assert.match(origem,/^\d+\.\d+\.\d+\.\d+$/)
  console.log('Origem TCP observada pelo PostgreSQL:',origem)
  executar('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',
    resolve('database/admin/preparar-hba-etapa14.ps1'),'-Original',originalHost,'-Diretorio',dir,
    '-Login',login,'-Banco',banco,'-EnderecoAutoridade',origem])
  const rollback = join(dir,'hba-rollback.conf')
  const candidato = join(dir,'hba-candidato.conf')
  assert.equal(hash(readFileSync(rollback)),hash(original))
  assert.equal(hash(docker(['exec',container,'cat',caminho])),hash(original))
  assert.equal(sql(`select count(*) from pg_stat_activity where usename='${login}';`),'0')
  alterado = true
  instalar(candidato)
  const regras = JSON.parse(consultarRegras())
  assert.ok(regras.every(r=>r.error===null))
  assert.ok(regras.slice(0,7).every(r=>r.user_name.length===1 && r.user_name[0]===login))
  assert.deepEqual(await comandoAdministrativo('select pg_reload_conf();'),['t'])
  // A conexão positiva espera o reload ser observado, pela recusa de um caminho antes permitido.
  let recarregou = false
  for (let tentativa=0; tentativa<20 && !recarregou; tentativa++) {
    try { recusarViaContainer(['-U',login,'-d',banco]); recarregou=true }
    catch { await new Promise(r=>setTimeout(r,100)) }
  }
  assert.ok(recarregou,'A política do socket não entrou em vigor.')
  assert.deepEqual(await postgres(banco),{origem,papel_restrito:true,tabela_privada:true})
  await assert.rejects(postgres(banco,randomBytes(32).toString('hex')), e=>e.code==='28P01')
  const bancos = JSON.parse(sql("select json_agg(datname order by datname) from pg_database where datallowconn;"))
  const recusados = bancos.filter(b=>b!==banco)
  for (let i=0;i<recusados.length;i+=8) {
    await Promise.all(recusados.slice(i,i+8).map(b=>assert.rejects(postgres(b), e=>
      e.code==='28000' && /pg_hba.conf rejects connection/.test(e.message))))
  }
  for (const endereco of ['127.0.0.1','::1']) {
    recusarViaContainer(['-h',endereco,'-U',login,'-d',banco])
    recusarViaContainer([`host=${endereco} user=${login} replication=true dbname=postgres`],true)
    assert.equal(docker(['exec',container,'psql','-X','-At','-h',endereco,'-U','postgres','-d','postgres','-c','select 1']).toString().trim(),'1')
  }
  recusarViaContainer([`user=${login} replication=true dbname=postgres`],true)
  assert.deepEqual(await comandoAdministrativo('select current_user;'),['postgres'])
  assert.equal(hash(docker(['exec',container,'cat',caminho])),hash(readFileSync(candidato)))
  writeFileSync(join(dir,'regras-depois.json'),JSON.stringify(regras,null,2)+'\n')
  writeFileSync(join(dir,'hba-hashes.json'),JSON.stringify({original:hash(original),ativo:hash(readFileSync(candidato))},null,2)+'\n')
  console.log(`SCRAM autorizado; senha incorreta e ${recusados.length} bancos alternativos recusados pelo HBA.`)
  console.log('Socket, IPv4/IPv6 alternativos e replicação recusados. Acesso administrativo preservado.')
} catch (erro) {
  if (alterado) {
    instalar(join(dir,'hba-rollback.conf'))
    assert.deepEqual(await comandoAdministrativo('select pg_reload_conf();'),['t'])
    assert.equal(hash(docker(['exec',container,'cat',caminho])),hash(original))
    console.log('HBA original restaurado após falha.')
  }
  throw erro
} finally {
  try {
    if (criado) {
      assert.equal(sql(`select count(*) from pg_stat_activity where usename='${login}';`),'0')
      sql(`drop role ${login};`)
      assert.equal(sql(`select count(*) from pg_roles where rolname='${login}';`),'0')
      console.log('Login de auditoria removido e zero sessões residuais.')
    }
  } finally {
    sessao.stdin.end()
    await fimSessao
  }
}
