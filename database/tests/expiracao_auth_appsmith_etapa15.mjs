import assert from 'node:assert/strict'
import { setTimeout as esperar } from 'node:timers/promises'
import { Client } from 'pg'

function claims(token) {
  return JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString('utf8'))
}

export async function verificarExpiracaoAuth({
  origemAuth, gateway, cenarios, post, interromperAuth, sessaoGoTrueExiste, controle, connectionString
}) {
  const renovar = refresh_token => post(origemAuth + '/token?grant_type=refresh_token', { refresh_token })
  const consultar = (c, token, nome = c.rpc, args = c.args) => post(gateway + '/rest/v1/rpc/' + nome, args, token)
  const conferirIdentidade = (c, sessao, sessaoInicial) => {
    assert.equal(sessao.user.id === c.id, true, 'Identidade autenticada divergente')
    const jwt = claims(sessao.access_token)
    assert.equal(jwt.sub === c.id, true, 'Identidade do JWT divergente')
    assert.match(jwt.session_id, /^[0-9a-f-]{36}$/)
    if (sessaoInicial) assert.equal(jwt.session_id === sessaoInicial, true, 'Renovação trocou a sessão')
    assert.ok(jwt.exp - jwt.iat <= 12 && jwt.exp > jwt.iat, 'JWT sintético sem duração curta')
    return jwt
  }
  const sessoes = await Promise.all(cenarios.map(async c => {
    const login = await post(origemAuth + '/token?grant_type=password', c.conta)
    assert.equal(login.status, 200, 'GoTrue recusou fixture de curta duração')
    const jwt = conferirIdentidade(c, login.dados)
    const acesso = await consultar(c, login.dados.access_token)
    assert.equal(acesso.status, 200, 'JWT recém-emitido recusado')
    c.validar(acesso.dados)
    assert.ok(Date.now() < jwt.exp * 1000, 'Renovação antecipada fora da janela')
    const cedo = await renovar(login.dados.refresh_token)
    assert.equal(cedo.status, 200, 'Renovação antecipada recusada')
    conferirIdentidade(c, cedo.dados, jwt.session_id)
    assert.equal(cedo.dados.refresh_token !== login.dados.refresh_token, true, 'Refresh não rotacionado')
    return { c, jwt, original: login.dados.access_token, refresh: cedo.dados.refresh_token }
  }))

  await interromperAuth(async () => {
    await assert.rejects(fetch(origemAuth + '/health', { signal: AbortSignal.timeout(300) }),
      'A pausa do GoTrue deveria interromper a conexão')
    assert.equal((await consultar(sessoes[0].c, sessoes[0].original)).status, 200,
      'PostgREST perdeu autorização JWT durante indisponibilidade isolada do Auth')
  })
  assert.equal((await fetch(origemAuth + '/health', { signal: AbortSignal.timeout(5000) })).status, 200)

  const pendentes = new Set(sessoes)
  const prazo = Math.max(...sessoes.map(s => s.jwt.exp * 1000)) + 45000
  while (pendentes.size && Date.now() < prazo) {
    await Promise.all([...pendentes].map(async s => {
      const r = await consultar(s.c, s.original)
      if (r.status === 401) {
        assert.ok(Date.now() >= s.jwt.exp * 1000, 'JWT recusado antes da expiração')
        assert.match(String(r.dados.message), /expir/i, 'A rejeição deve informar expiração')
        pendentes.delete(s)
      } else {
        assert.equal(r.status, 200, 'Resposta inesperada enquanto se aguardava expiração')
      }
    }))
    if (pendentes.size) await esperar(400)
  }
  assert.equal(pendentes.size, 0, 'PostgREST aceitou access token além da tolerância observada')

  await Promise.all(sessoes.map(async s => {
    const tarde = await renovar(s.refresh)
    assert.equal(tarde.status, 200, 'Refresh válido falhou após expiração do access')
    conferirIdentidade(s.c, tarde.dados, s.jwt.session_id)
    s.acesso = tarde.dados.access_token
    s.refresh = tarde.dados.refresh_token
    const acesso = await consultar(s.c, s.acesso)
    assert.equal(acesso.status, 200)
    s.c.validar(acesso.dados)
  }))
  console.log('OK GoTrue/PostgREST: expiração real, renovação antes e depois, interrupção e mesma identidade em seis perfis')

  const operador = sessoes.find(s => s.c.perfil === 'operador')
  assert.equal(await sessaoGoTrueExiste(operador.jwt.session_id), true)
  const logout = await fetch(origemAuth + '/logout?scope=local', {
    method: 'POST', headers: { Authorization: 'Bearer ' + operador.acesso }, signal: AbortSignal.timeout(5000)
  })
  assert.equal(logout.ok, true, 'Logout sintético recusado')
  assert.equal(await sessaoGoTrueExiste(operador.jwt.session_id), false, 'Sessão persistiu após o logout')
  assert.ok((await renovar(operador.refresh)).status >= 400, 'Refresh encerrado ainda aceito')
  assert.equal((await consultar(operador.c, operador.acesso)).status, 200, 'Access residual mudou de contrato')

  const observador = new Client({ connectionString, connectionTimeoutMillis: 3000, statement_timeout: 5000 })
  await observador.connect()
  try {
    for (const { c, acesso } of sessoes) {
      await controle.query('begin')
      try {
        if (c.worker) {
          await controle.query('update magika_private.vinculos_workers_operacionais set revogado_em=clock_timestamp() where worker_id=$1', [c.worker])
        } else if (c.perfil === 'administrador') {
          await controle.query("update magika_private.usuarios_perfis set perfil='operador' where usuario_id=$1", [c.id])
        } else {
          await controle.query('update magika_private.usuarios_perfis set ativo=false where usuario_id=$1', [c.id])
        }
        const pendente = c.worker ? consultar(c, acesso) : c.perfil === 'administrador'
          ? consultar(c, acesso, 'crm_decidir_investigacao_notificacao', {
            p_investigacao_id: '00000000-0000-0000-0000-000000000000',
            p_resultado: 'inconclusivo', p_justificativa: 'Fixture de rebaixamento'
          })
          : consultar(c, acesso, 'crm_listar_notificacoes_indeterminadas', { p_limite: 1 })
        pendente.catch(() => {})
        let bloqueada = false
        for (let tentativa = 0; tentativa < 80 && !bloqueada; tentativa++) {
          const { rows: [r] } = await observador.query(
            'select exists(select 1 from pg_stat_activity where $1::int=any(pg_blocking_pids(pid))) as bloqueada',
            [controle.processID])
          bloqueada = r.bloqueada
          if (!bloqueada) await esperar(25)
        }
        assert.equal(bloqueada, true, 'Operação não aguardou a alteração concorrente')
        await controle.query('commit')
        const depois = await pendente
        assert.equal(depois.status, 403, 'Operação com acesso retirado não foi negada')
        assert.equal(depois.dados.code, '42501')
        if (c.perfil === 'administrador') {
          const rebaixado = await consultar(c, acesso)
          assert.equal(rebaixado.status, 200)
          assert.equal(rebaixado.dados.perfil, 'operador')
        }
      } finally {
        await controle.query('rollback')
      }
    }
  } finally {
    await observador.end()
  }
  console.log('OK autenticação separada da autorização: logout encerrou sessão e refresh, JWT residual aceito; revogação concorrente negou operações')
}
