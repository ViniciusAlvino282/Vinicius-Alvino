import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { Pool } from 'pg'
import { criarAutoridadeWhatsAppSimulado } from './autoridadeWhatsAppSimulado.js'
import { criarCredenciaisTransporte, criarServidorWhatsAppSimulado } from './transporteWhatsAppSimulado.js'

async function iniciar() {
  // O supervisor confiável entrega a configuração por um canal privado.
  const entrada = createInterface({ input: process.stdin, crlfDelay: Infinity })
  const linhas = entrada[Symbol.asyncIterator]()
  const { value: linha } = await linhas.next()
  const { banco, usuario, senha, portaBanco, porta, execucaoId, titularId, token, expiraEm } = JSON.parse(linha)
  const credenciais = criarCredenciaisTransporte({ execucaoId, titularId, token, expiraEm })
  const portaValida = valor => Number.isInteger(valor) && valor >= 1 && valor <= 65535
  if (!/^magika_adaptador_[a-f0-9]{8}$/.test(banco) ||
      !/^magika_login_[a-z0-9_]+$/.test(usuario) ||
      typeof senha !== 'string' || !senha ||
      !portaValida(portaBanco) || !Number.isInteger(porta) || porta < 0 || porta > 65535) {
    throw new Error('Configuração local inválida.')
  }
  const conexao = new Pool({
    host: '127.0.0.1', port: portaBanco, database: banco, user: usuario, password: senha,
    max: 4, connectionTimeoutMillis: 2000, statement_timeout: 5000
  })
  try {
    const { rows: [papel] } = await conexao.query(`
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
    if (!papel?.valido) throw new Error('Login delegado incompatível.')
    conexao.on('error', () => console.error('Conexão ociosa da autoridade encerrada.'))
    const autoridade = criarAutoridadeWhatsAppSimulado(conexao, credenciais.titularId)
    const servidor = criarServidorWhatsAppSimulado({ autoridade, credenciais })
    servidor.listen(porta, '127.0.0.1')
    await once(servidor, 'listening')
    console.log(servidor.address().port)
    const encerrar = () => {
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
        if (comando.acao === 'revogar') credenciais.revogar()
        else if (comando.acao === 'rotacionar') credenciais.rotacionar(comando.token, comando.expiraEm)
        else throw new Error('Comando de controle inválido.')
        console.log('credencial atualizada')
      } catch {
        console.error('Controle de credencial recusado.')
      }
    }
  } catch (erro) {
    await conexao.end()
    throw erro
  }
}

iniciar().catch(() => {
  process.stdin.destroy()
  console.error('Autoridade simulada indisponível.')
  process.exitCode = 1
})
