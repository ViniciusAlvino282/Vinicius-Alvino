import assert from 'node:assert/strict'
import { randomUUID, randomBytes } from 'node:crypto'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { mkdtemp, mkdir, rm } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { stripVTControlCharacters } from 'node:util'
import test from 'node:test'

const fake = 'data:text/javascript,'+encodeURIComponent(`
  export function createWhatsApp() {
    return {
      start() {}, async stop() {}, async waitOpen() {},
      isOpen() { return true },
      socket() { throw new Error('Fixture sem mutacao externa') }
    }
  }
`)
const isolador = 'data:text/javascript,'+encodeURIComponent(`
  import { registerHooks } from 'node:module';
  registerHooks({ resolve(especificador, contexto, resolver) {
    if (especificador === './whatsapp.js') return { url: ${JSON.stringify(fake)}, shortCircuit: true };
    if (especificador === '@whiskeysockets/baileys') throw new Error('Transporte real bloqueado no teste');
    return resolver(especificador, contexto);
  }});
`)

for (const [arquivo, modo, alvo, limite, finalidade, rpc] of [
  ['worker.js','WORKER_MODE',null,null,'notificacao','reivindicar_notificacoes'],
  ['workerInclusaoGrupos.js','WORKER_INCLUSAO_MODE','WORKER_INCLUSAO_OPERACAO_ID','WORKER_INCLUSAO_CONFIRMA_ADICAO','inclusao','reivindicar_inclusao_especifica_grupo_whatsapp'],
  ['workerGrupos.js','WORKER_GRUPOS_MODE','WORKER_GRUPOS_OPERACAO_ID','WORKER_GRUPOS_CONFIRMA_REMOCAO','remocao','reivindicar_remocao_especifica_grupo_whatsapp'],
  ['workerCriacaoGrupos.js','WORKER_CRIACAO_MODE','WORKER_CRIACAO_TURMA_ID','WORKER_CRIACAO_CONFIRMA_WHATSAPP','criacao','reservar_criacao_grupo_whatsapp_multipla']
]) {
  test(arquivo+' autentica e consulta a fila operacional por RPC no laboratorio',async () => {
    const pasta = await mkdtemp(join(tmpdir(),'magika-worker-h1-'))
    const sessao = join(pasta,'wa'), journal = join(pasta,'journal')
    await Promise.all([mkdir(sessao),mkdir(journal)])
    const [usuario,worker,bot,idSessao,idAlvo] = Array.from({length:5},()=>randomUUID())
    const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
    const token = encode({alg:'HS256',typ:'JWT'})+'.'+encode({
      sub:usuario,role:'authenticated',exp:Math.floor(Date.now()/1000)+3600
    })+'.Zml4dHVyZQ'
    const chamadas = []
    let erroServidor
    let filho
    const server = createServer(async (req,res) => {
      try {
        const path = new URL(req.url,'http://127.0.0.1').pathname
        const chunks = []
        for await (const chunk of req) chunks.push(chunk)
        const dados = chunks.length ? JSON.parse(Buffer.concat(chunks)) : {}
        res.setHeader('content-type','application/json')
        if (path === '/auth/v1/token') {
          chamadas.push('auth')
          res.end(JSON.stringify({access_token:token,refresh_token:'fixture',expires_in:3600,
            token_type:'bearer',user:{id:usuario}}))
          return
        }
        if (path === '/auth/v1/logout') {
          res.writeHead(204).end()
          return
        }
        assert.equal(req.headers.authorization,'Bearer '+token)
        assert.equal(dados.p_worker_id,worker)
        if (path.endsWith('/verificar_worker_operacional')) {
          chamadas.push('vinculo')
          assert.deepEqual(dados,{p_worker_id:worker,p_bot_id:bot,p_sessao_id:idSessao,p_finalidade:finalidade})
          res.end('true')
        } else if (path.endsWith('/consultar_grupo_turma_worker')) {
          chamadas.push('turma')
          assert.equal(dados.p_turma_id,idAlvo)
          res.end('null')
        } else if (path.endsWith('/executar_rpc_worker_operacional')) {
          chamadas.push(dados.p_rpc)
          assert.equal(dados.p_rpc,rpc)
          assert.equal(dados.p_dados.p_operacao_id ?? dados.p_dados.p_turma_id,idAlvo)
          if (finalidade==='criacao') assert.equal(dados.p_dados.p_max_participantes,20)
          res.end(finalidade==='criacao'?'{"status":"aguardando_aluno"}':'[]')
        } else {
          assert.equal(finalidade,'notificacao')
          assert.ok(path.endsWith('/'+rpc))
          chamadas.push(rpc)
          res.end('[]')
          setTimeout(()=>filho?.kill('SIGINT'),100)
        }
      } catch(e) {
        erroServidor=e
        res.writeHead(500).end('{}')
      }
    })
    server.listen(0,'127.0.0.1')
    await once(server,'listening')
    const env={SystemRoot:process.env.SystemRoot,[modo]:'PRODUCAO',
      ...(alvo&&{[alvo]:idAlvo}), ...(limite&&{[limite]:'SIM'}),
      WORKER_CONFIRMA_PRODUCAO:'SIM',WA_DEDICADO_CONFIRMADO:'SIM',
      WA_AUTH_DIR:sessao,WA_CRIACAO_JOURNAL_DIR:journal,WA_CRIACAO_JOURNAL_HMAC:randomBytes(32).toString('hex'),
      WA_NOTIFICACAO_JOURNAL_DIR:journal,WA_NOTIFICACAO_JOURNAL_HMAC:randomBytes(32).toString('hex'),
      SUPABASE_URL:'http://127.0.0.1:'+server.address().port,SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
      WORKER_AUTH_EMAIL:'fixture@example.invalid',WORKER_AUTH_PASSWORD:randomUUID(),
      WORKER_OPERACIONAL_ID:worker,WORKER_BOT_ID:bot,WORKER_SESSAO_ID:idSessao}
    filho=spawn(process.execPath,['--import',isolador,fileURLToPath(new URL('../src/'+arquivo,import.meta.url))],{env})
    let log=''
    for (const canal of [filho.stdout,filho.stderr]) canal.on('data',bloco=>{log+=bloco})
    const timeout=setTimeout(()=>filho.kill(),5000)
    try {
      const [codigo]=await once(filho,'close')
      if(erroServidor) throw erroServidor
      if(finalidade!=='notificacao') assert.equal(codigo,0,log)
      assert.deepEqual(chamadas,['auth','vinculo',...(finalidade==='criacao'?['turma']:[]),rpc], 'Inicializacao incompleta: '+log.replaceAll(token,'[token]').replaceAll(env.WORKER_AUTH_PASSWORD,'[senha]').replaceAll(env.WA_NOTIFICACAO_JOURNAL_HMAC,'[hmac]').replaceAll(env.WA_CRIACAO_JOURNAL_HMAC,'[hmac]'))
      const texto = stripVTControlCharacters(log)
      assert.ok(!texto.includes(token) && !texto.includes(env.WORKER_AUTH_PASSWORD))
    } finally {
      clearTimeout(timeout)
      server.closeAllConnections()
      await new Promise(resolve=>server.close(resolve))
      await rm(pasta,{recursive:true,force:true})
    }
  })
}

for(const caso of ['ausente','chave_invalida','sobreposto','diretorio_inexistente']) {
  test('worker notificacao recusa journal '+caso+' antes da autenticacao', {timeout:10000}, async () => {
    const pasta=await mkdtemp(join(tmpdir(),'magika-journal-cli-'))
    const sessao=join(pasta,'wa'), journal=join(pasta,'journal')
    await mkdir(sessao); await mkdir(journal)
    let chamadas=0
    const server=createServer((req,res)=>{ chamadas++; res.writeHead(500).end('{}') })
    server.listen(0,'127.0.0.1')
    await once(server,'listening')
    const chave=randomBytes(32).toString('hex')
    const senha=randomUUID()
    const env={SystemRoot:process.env.SystemRoot,WORKER_MODE:'PRODUCAO',WORKER_CONFIRMA_PRODUCAO:'SIM',
      WA_AUTH_DIR:sessao,WA_NOTIFICACAO_JOURNAL_DIR:caso==='sobreposto'?sessao:caso==='diretorio_inexistente'?join(pasta,'ausente'):journal,
      WA_NOTIFICACAO_JOURNAL_HMAC:caso==='chave_invalida'?'invalida':chave,
      SUPABASE_URL:'http://127.0.0.1:'+server.address().port,SUPABASE_PUBLISHABLE_KEY:'sb_publishable_fixture',
      WORKER_AUTH_EMAIL:'fixture@example.invalid',WORKER_AUTH_PASSWORD:senha,
      WORKER_OPERACIONAL_ID:randomUUID(),WORKER_BOT_ID:randomUUID(),WORKER_SESSAO_ID:randomUUID()}
    if(caso==='ausente') delete env.WA_NOTIFICACAO_JOURNAL_DIR
    const filho=spawn(process.execPath,['--import',isolador,fileURLToPath(new URL('../src/worker.js',import.meta.url))],{env})
    let log=''
    for(const canal of [filho.stdout,filho.stderr]) canal.on('data',b=>{log+=b})
    const timer=setTimeout(()=>filho.kill('SIGKILL'),5000)
    try {
      const [codigo]=await once(filho,'close')
      assert.equal(codigo,1)
      assert.equal(chamadas,0)
      const texto = stripVTControlCharacters(log)
      assert.match(texto,/Erro fatal no worker/)
      assert.ok(!texto.includes(chave)&&!texto.includes(senha))
    } finally {
      clearTimeout(timer)
      server.closeAllConnections()
      await new Promise(resolve=>server.close(resolve))
      await rm(pasta,{recursive:true,force:true})
    }
  })
}
