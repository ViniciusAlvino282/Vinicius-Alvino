import assert from 'node:assert/strict'
import { createHmac, randomBytes, randomUUID } from 'node:crypto'
import { Client } from 'pg'
import { aguardarBloqueio, definirPapel } from './concorrencia_reivindicacoes_compostas_etapa15.mjs'

export async function verificarConcorrenciaJournal(controle, connectionString) {
  const url = new URL(connectionString)
  assert.equal(url.hostname, '127.0.0.1')
  assert.match(url.pathname, /^\/magika_concorrencia_[a-f0-9]{10}$/)
  assert.equal(url.username, 'postgres')
  const [a, b] = Array.from({ length: 2 }, () => new Client({
    connectionString, connectionTimeoutMillis: 3000, statement_timeout: 8000
  }))
  const [admin, usu, sessaoAdmin, bot, sessao, worker, aluno, notificacao, esgotada, investigacao] =
    Array.from({ length: 10 }, () => randomUUID())
  const chave = randomBytes(32)
  const rpc = async (c, sql, params) => (await c.query(sql, params)).rows[0].valor
  const comoWorker = c => definirPapel(c, 'authenticated', usu)
  const comoAdmin = async c => {
    await definirPapel(c, 'authenticated', admin)
    await c.query("select set_config('request.jwt.claims',$1,true)", [
      JSON.stringify({ sub: admin, role: 'authenticated', session_id: sessaoAdmin })
    ])
  }
  const disputar = async (primeira, segunda) => {
    const inicial = await primeira()
    const pendente = segunda()
    pendente.catch(() => {})
    await aguardarBloqueio(controle, a.processID, b.processID)
    await a.query('commit')
    return [inicial, await pendente]
  }
  try {
    await Promise.all([a.connect(), b.connect()])
    await controle.query('insert into auth.users(id) values ($1),($2)', [admin, usu])
    await controle.query("insert into auth.sessions(id,user_id,created_at,updated_at,aal) values($1,$2,now(),now(),'aal1')",
      [sessaoAdmin, admin])
    await controle.query("insert into magika_private.usuarios_perfis(usuario_id,perfil,ativo) values($1,'administrador',true)", [admin])
    await controle.query("insert into public.bots(id,nome,telefone,ativo,habilitado_operacao) values($1,'Fixture concorrente journal','+5581999900966',true,true)", [bot])
    await controle.query("insert into public.configuracoes_bot(bot_id,limite_tentativas) values($1,3) on conflict(bot_id) do update set limite_tentativas=3", [bot])
    await controle.query("insert into public.sessoes_bot(id,bot_id,estado,conectado_em) values($1,$2,'conectado',now())", [sessao, bot])
    await controle.query(`insert into magika_private.vinculos_workers_operacionais(worker_id,sessao_id,usuario_id,finalidade,valido_ate)
      values($1,$2,$3,'notificacao',now()+interval '1 hour')`, [worker, sessao, usu])
    await controle.query('insert into magika_private.chaves_recuperacao_journal_notificacao values ($1,$2)', [worker, chave])
    await controle.query("insert into public.alunos(id,nome,telefone) values($1,'Fixture concorrente journal','+5581999900965')", [aluno])
    await controle.query(`insert into public.notificacoes(id,aluno_id,tipo,canal,chave_evento,mensagem,agendada_para,tentativas)
      values($1,$3,'mensagem_manual','whatsapp',$1::uuid::text,'Fixture',now()-interval '3 days',0),
            ($2,$3,'mensagem_manual','whatsapp',$2::uuid::text,'Fixture',now()-interval '3 days',5)`,
      [notificacao, esgotada, aluno])

    await comoWorker(a)
    const { rows: lote } = await a.query('select notificacao_id,lease_token from public.reivindicar_notificacoes(100,$1,180)', [worker])
    const lease = lote.find(n => n.notificacao_id === notificacao).lease_token
    assert.ok(!lote.some(n => n.notificacao_id === esgotada))
    await a.query('commit')
    const reservar = c => rpc(c, 'select public.reservar_envio_notificacao($1,$2,$3) as valor', [notificacao, worker, lease])

    await comoWorker(a)
    await assert.rejects(rpc(a, 'select public.iniciar_envio_notificacao($1,$2,$3) as valor', [notificacao, worker, lease]), { code: '42501' })
    await a.query('rollback')
    await Promise.all([comoWorker(a), comoWorker(b)])
    const [reserva, repetida] = await disputar(() => reservar(a), () => reservar(b))
    assert.equal(reserva.notificacaoId, notificacao)
    assert.equal(repetida, null)
    await b.query('commit')
    const confirmar = c => rpc(c, 'select public.marcar_notificacao_enviada($1,$2,$3,$4) as valor',
      [notificacao, reserva.messageId, worker, lease])
    await comoWorker(a)
    await assert.rejects(confirmar(a), { code: '42501', message: /journal correlacionado/ })
    await a.query('rollback')

    await controle.query("update public.notificacoes set lease_expires_at=now()-interval '1 second' where id=$1", [notificacao])
    await comoWorker(a)
    assert.equal(await confirmar(a), false)
    const recuperavel = await a.query('select notificacao_id from public.reivindicar_notificacoes(100,$1,180)', [worker])
    assert.ok(!recuperavel.rows.some(n => n.notificacao_id === notificacao || n.notificacao_id === esgotada))
    await a.query('commit')
    await a.query('begin')
    await a.query('update magika_private.vinculos_workers_operacionais set revogado_em=clock_timestamp() where worker_id=$1', [worker])
    await comoWorker(b)
    const recusada = assert.rejects(confirmar(b), { code: '42501' })
    await aguardarBloqueio(controle, a.processID, b.processID)
    await a.query('commit')
    await recusada
    await b.query('rollback')

    const envelope = (fase, observadoEm) => {
      const conteudo = JSON.stringify({ versao: 1, ambiente: 'PRODUCAO', execucaoId: null, ...reserva, fase, observadoEm })
      const assinatura = createHmac('sha256', chave).update('magika:notificacao:v1\n').update(conteudo).digest('hex')
      return [reserva.tentativaId, conteudo, assinatura]
    }
    const preparado = envelope('preparada', '2026-12-03T00:00:00.000Z')
    const retorno = envelope('retorno_local', '2026-12-03T00:00:01.000Z')
    const recuperar = (c, params) => rpc(c, 'select public.crm_recuperar_evidencia_journal_notificacao($1,$2,$3) as valor', params)
    await Promise.all([comoAdmin(a), comoAdmin(b)])
    const [primeira, segunda] = await disputar(() => recuperar(a, preparado), () => recuperar(b, preparado))
    assert.equal(primeira.resultado, 'registrada')
    assert.deepEqual(segunda, { resultado: 'ja_registrada', evidencia_id: primeira.evidencia_id })
    assert.equal((await recuperar(b, envelope('preparada', '2026-12-03T00:00:02.000Z'))).resultado, 'conflito')
    assert.equal((await recuperar(b, retorno)).resultado, 'registrada')
    await b.query('commit')

    const solicitar = c => rpc(c, 'select public.crm_solicitar_investigacao_notificacao($1,$2,$3,$4) as valor',
      [investigacao, notificacao, reserva.tentativaId, 'Investigacao concorrente'])
    await Promise.all([comoAdmin(a), comoAdmin(b)])
    assert.deepEqual(await disputar(() => solicitar(a), () => solicitar(b)), [investigacao, investigacao])
    await b.query('commit')
    const decidir = c => rpc(c, 'select public.crm_decidir_investigacao_notificacao($1,$2,$3,$4) as valor',
      [investigacao, 'inconclusivo', 'Decisao concorrente', [primeira.evidencia_id]])
    await Promise.all([comoAdmin(a), comoAdmin(b)])
    assert.deepEqual(await disputar(() => decidir(a), () => decidir(b)), [investigacao, investigacao])
    await b.query('commit')

    const { rows: [estado] } = await controle.query('select status,tentativas,lease_token from public.notificacoes where id=$1', [notificacao])
    assert.deepEqual(estado, { status: 'resultado_indeterminado', tentativas: 1, lease_token: null })
    await controle.query('update magika_private.usuarios_perfis set ativo=false where usuario_id=$1', [admin])
    await controle.query('update public.bots set habilitado_operacao=false where id=$1', [bot])
    console.log('OK concorrencia Bloco A: reserva, evidencia, investigacao, decisao, revogacao, expiracao e limite')
  } finally {
    await Promise.allSettled([a.end(), b.end()])
  }
}
