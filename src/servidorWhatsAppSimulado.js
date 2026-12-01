import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { setTimeout as esperar } from 'node:timers/promises'
import { criarAutoridadeWhatsAppSimulado } from './autoridadeWhatsAppSimulado.js'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado } from './transporteWhatsAppSimulado.js'

const diagnostico = process.argv[2] === '--diagnostico-etapa14'
let fase = 'stdin'
function marcarFase(nome) {
  fase = nome
  if (diagnostico) console.log('FASE_SERVIDOR=' + nome)
}

async function conectar(conexao, somenteLeitura) {
  const prazo = Date.now() + 2000
  for (;;) {
    try {
      return await conexao.connect()
    } catch (erro) {
      if (!somenteLeitura || erro.code !== '53300' || Date.now() >= prazo) throw erro
      await esperar(100)
    }
  }
}

async function iniciar() {
  marcarFase('stdin')
  // O supervisor confiável entrega a configuração por um canal privado.
  const entrada = createInterface({ input: process.stdin, crlfDelay: Infinity })
  const linhas = entrada[Symbol.asyncIterator]()
  let { value: linha } = await linhas.next()
  marcarFase('json')
  const configuracao = JSON.parse(linha)
  linha = undefined
  const credenciais = criarCredenciaisTransporte({
    execucaoId: configuracao.execucaoId, titularId: configuracao.titularId,
    token: configuracao.token, expiraEm: configuracao.expiraEm
  })
  delete configuracao.token
  const { banco, usuario, senha, portaBanco, porta, execucaoId, somenteLeitura } = configuracao
  const portaValida = valor => Number.isInteger(valor) && valor >= 1 && valor <= 65535
  if (!/^magika_adaptador_[a-f0-9]{8}$/.test(banco) ||
      !/^magika_login_[a-z0-9_]+$/.test(usuario) ||
      typeof senha !== 'string' || !senha ||
      !portaValida(portaBanco) || !Number.isInteger(porta) || porta < 0 || porta > 65535) {
    throw new Error('Configuração local inválida.')
  }
  marcarFase('dependencia_pg')
  const { Pool } = await import('pg')
  const conexao = new Pool({
    host: '127.0.0.1', port: portaBanco, database: banco, user: usuario, password: senha,
    max: somenteLeitura ? 1 : 4, connectionTimeoutMillis: 2000, statement_timeout: 5000,
    ...(somenteLeitura && {
      application_name: 'magika-ipc-' + execucaoId,
      idleTimeoutMillis: 0,
      options: '-c default_transaction_read_only=on'
    })
  })
  try {
    marcarFase('autenticacao_pg')
    const cliente = await conectar(conexao, somenteLeitura)
    try {
      marcarFase('permissoes_pg')
      const consulta = await cliente.query(`
        select session_user = current_user
          and not (rolsuper or rolcreatedb or rolcreaterole or rolreplication or rolbypassrls)
          and pg_has_role(current_user, 'magika_simulador', 'USAGE')
          and not pg_has_role(current_user, 'magika_simulador', 'SET')
          and (select count(*) from pg_catalog.pg_auth_members where member = papel.oid
            and roleid = 'magika_simulador'::regrole and not admin_option) = 1
          and (select count(*) from pg_catalog.pg_auth_members where member = papel.oid) = 1
          and has_function_privilege(current_user,
            'integracao_privada.acionar_transporte_simulado(uuid,uuid,text,text,text)','EXECUTE') as valido
          from pg_catalog.pg_roles papel where rolname = current_user
      `)
      if (!consulta.rows[0]?.valido) {
        marcarFase('papel_incompativel')
        throw new Error('Login delegado incompativel.')
      }
      if (somenteLeitura) {
        marcarFase('confirmar_sessao_servidor')
        const { rows: [sessao] } = await cliente.query(`
          SELECT count(*) = 1
            AND coalesce(bool_or(pid = pg_backend_pid()), false)
            AND current_setting('transaction_read_only') = 'on' AS confirmada
          FROM pg_catalog.pg_stat_activity
          WHERE datname = current_database() AND usename = session_user
            AND backend_type = 'client backend' AND application_name = $1
        `, ['magika-ipc-' + execucaoId])
        if (!sessao?.confirmada) throw new Error('Sessao do servidor nao confirmada.')
      }
    } finally {
      cliente.release()
    }
    conexao.on('error', () => console.error('Conexão ociosa da autoridade encerrada.'))
    const autoridade = somenteLeitura ? {
      async consultar() {
        await conexao.query('SELECT 1')
        return { disponivel: true }
      }
    } : criarAutoridadeWhatsAppSimulado(conexao, credenciais.titularId)
    const servidor = criarServidorWhatsAppSimulado({ autoridade, credenciais })
    marcarFase('bind_http')
    servidor.listen(porta, '127.0.0.1')
    await once(servidor, 'listening')
    if (diagnostico && somenteLeitura) console.log('SESSAO_SERVIDOR=confirmada')
    console.log(servidor.address().port)
    let encerrando = false
    const encerrar = () => {
      if (encerrando) return
      encerrando = true
      credenciais.revogar()
      entrada.close()
      process.stdin.destroy()
      servidor.close(() => void conexao.end())
    }
    process.once('SIGINT', encerrar)
    process.once('SIGTERM', encerrar)
    for await (const valor of linhas) {
      try {
        const comando = JSON.parse(valor)
        if (comando.acao === 'encerrar' && somenteLeitura) break
        if (comando.acao === 'revogar') credenciais.revogar()
        else if (comando.acao === 'rotacionar') credenciais.rotacionar(comando.token, comando.expiraEm)
        else throw new Error('Comando de controle inválido.')
        console.log('credencial atualizada')
      } catch {
        console.error('Controle de credencial recusado.')
      }
    }
    if (somenteLeitura) encerrar()
  } catch (erro) {
    await conexao.end()
    throw erro
  }
}

iniciar().catch(erro => {
  process.stdin.destroy()
  if (diagnostico) {
    const codigo = /^(?:[0-9A-Z]{5}|ECONNREFUSED|ECONNRESET|ETIMEDOUT|EADDRINUSE|EACCES|ERR_MODULE_NOT_FOUND)$/.test(erro?.code)
      ? erro.code : 'sem_codigo'
    console.log('FALHA_SERVIDOR=' + fase + ':' + codigo)
  } else {
    console.error('Autoridade simulada indisponivel.')
  }
  process.exitCode = 1
})
