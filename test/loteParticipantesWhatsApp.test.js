import assert from 'node:assert/strict'
import test from 'node:test'
import { readFile } from 'node:fs/promises'
import { runInNewContext } from 'node:vm'
import { normalizarJid, normalizarTelefone } from '../src/baileysGrupos.js'
import {
  criarFilaMutacaoParticipantes, executarLotesParticipantes, idsLoteParticipantes, validarVagaNoGrupo
} from '../src/loteParticipantesWhatsApp.js'

const grupo = '120363000000222222@g.us'
const jid = i => `5581700${String(i).padStart(6, '0')}@s.whatsapp.net`
const metadata = (...ids) => ({ id: grupo, participants: ids.map(id => ({ id })) })
const bot = jid(0)

test('remoção autoriza, marca e resolve com o PN cadastrado mesmo quando o WhatsApp retorna a variante', async () => {
  const codigo = await readFile(new URL('../src/workerGrupos.js', import.meta.url), 'utf8')
  const cadastrado = '5581991234567@s.whatsapp.net'
  const observado = '558191234567@s.whatsapp.net'
  const fases = []
  const chamadas = []
  const confirmacoes = []
  const falhas = []
  let presente = true
  const processar = runInNewContext(codigo.slice(codigo.indexOf('async function processarOperacao('),
    codigo.indexOf('async function reivindicarOperacao(')) + '\nprocessarOperacao', {
    console: { log() {}, error() {} }, encerrando:false, workerId:'worker', rpc:async () => {},
    normalizarTelefone, validarBancoAntesDaRemocao:async () => ({ valido:true }),
    transicionarMutacao:async (_rpc, _op, _worker, fase, pn) => {
      fases.push([fase,pn])
      return fase === 'retorno' || pn === cadastrado
    },
    hashPnMutacao:() => 'hash', confirmarRemocao:async (_op,evidencia) => confirmacoes.push(evidencia),
    finalizarOperacao:async (...args) => falhas.push(args),
    adapter:{
      consultarGrupo:async () => presente
        ? { encontrados:[{}], statusIdentificacao:'inequivoca', alvoAindaPresente:true, botAdministrador:true, participanteJid:observado }
        : { encontrados:[], statusIdentificacao:'ausente', listaComparavelNoModo:true },
      async removerParticipante(_grupo,pn,{onMutationStart}) {
        await onMutationStart()
        chamadas.push(pn)
        presente = false
      }
    }
  })
  await processar({ operacao_id:'op', aluno_id:'aluno', grupo_id:'grupo', grupo_jid:grupo,
    aluno_telefone:'+5581991234567', lease_expires_at:new Date(Date.now()+60000).toISOString() })
  assert.deepEqual(fases,[['autorizar',cadastrado],['iniciar',cadastrado],['retorno',undefined]])
  assert.deepEqual(chamadas,[cadastrado])
  assert.equal(confirmacoes[0]?.membro_ausente_confirmado,true)
  assert.deepEqual(falhas,[])
})

test('processa mais de vinte operações autorizadas e continua após uma falha de lote', async () => {
  const ids = Array.from({ length: 41 }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`)
  const lotes = []
  await assert.rejects(executarLotesParticipantes(idsLoteParticipantes(ids.join(',')), async lote => {
    lotes.push(lote)
    if (lotes.length === 1) throw new Error('falha no primeiro lote')
  }), /falha no primeiro lote/)
  assert.deepEqual(lotes.map(lote => lote.length), [20, 20, 1])
  assert.deepEqual(lotes.flat(), ids)
  assert.throws(() => idsLoteParticipantes(ids[0] + ',' + ids[0]), /IDs de operações distintos/)
})

test('capacidade inclui o bot e impede apenas a inclusão que excederia 1024', async () => {
  const membros = [bot, ...Array.from({ length: 1022 }, (_, i) => jid(i + 1))]
  const chamadas = []
  const marcadores = []
  const sock = {
    groupMetadata: async () => metadata(...membros),
    groupParticipantsUpdate: async (id, jids, acao) => {
      chamadas.push({ id, jids, acao })
      membros.push(...jids)
      return jids.map(jid => ({ jid, status: '200' }))
    }
  }
  const enviar = criarFilaMutacaoParticipantes(normalizarJid)
  const resultado = await Promise.allSettled([1023, 1024].map(i =>
    enviar(sock, grupo, jid(i), 'add', () => marcadores.push(i), () => true)))
  assert.deepEqual(chamadas, [{ id: grupo, jids: [jid(1023)], acao: 'add' }])
  assert.deepEqual(marcadores, [1023])
  assert.equal(membros.length, 1024)
  assert.equal(resultado[0].status, 'fulfilled')
  assert.equal(resultado[1].reason.codigo, 'capacidade_grupo_whatsapp')
  assert.throws(() => validarVagaNoGrupo(metadata(...membros)), { codigo: 'capacidade_grupo_whatsapp' })
})

test('inclusão em lote envia os PNs e separa respostas em LID previamente comprovado', async () => {
  const enviar = criarFilaMutacaoParticipantes(normalizarJid, { esperado:2 })
  const sock = {
    groupMetadata: async () => metadata(bot),
    async groupParticipantsUpdate(id, ids, acao) {
      assert.deepEqual([id,ids,acao],[grupo,[jid(1),jid(2)],'add'])
      return [{ jid:'2002@lid',status:'403' },{ jid:'2001@lid',status:'200' }]
    }
  }
  const respostas = await Promise.all([1,2].map(i =>
    enviar(sock,grupo,jid(i),'add',() => {},() => true,`200${i}@lid`)))
  assert.deepEqual(respostas.map(([r]) => r.status),['200','403'])
})

test('preenche um único grupo em lotes técnicos e conserva todas as inclusões excedentes como impedidas', async () => {
  const membros = [bot]
  const tamanhos = []
  const sock = {
    groupMetadata: async () => metadata(...membros),
    groupParticipantsUpdate: async (id, ids) => {
      assert.equal(id, grupo)
      tamanhos.push(ids.length)
      membros.push(...ids)
      return ids.map(jid => ({ jid, status: '200' }))
    }
  }
  const enviar = criarFilaMutacaoParticipantes(normalizarJid)
  const resultados = await Promise.allSettled(Array.from({ length: 1025 }, (_, i) =>
    enviar(sock, grupo, jid(i + 1), 'add', () => {}, () => true)))
  assert.equal(new Set(membros).size, 1024)
  assert.equal(tamanhos.length, 52)
  assert.equal(Math.max(...tamanhos), 20)
  assert.ok(resultados.slice(0, 1023).every(r => r.status === 'fulfilled'))
  assert.ok(resultados.slice(1023).every(r => r.reason.codigo === 'capacidade_grupo_whatsapp'))
})

test('inclusão e remoção em lotes separam respostas reordenadas, erro, omissão e lease rejeitado', async () => {
  for (const acao of ['add', 'remove']) {
    const chamadas = []
    const sock = {
      groupMetadata: async () => metadata(bot),
      groupParticipantsUpdate: async (id, jids, recebida) => {
        chamadas.push([id, jids, recebida])
        return [{ jid: jid(2), status: '403' }, { jid: jid(1), status: '200' }]
      }
    }
    const enviar = criarFilaMutacaoParticipantes(normalizarJid)
    const resultados = await Promise.allSettled([1, 2, 3, 4, 5].map(i =>
      enviar(sock, grupo, jid(i), acao, () => {
        if (i === 4) throw new Error('marcador rejeitado')
      }, () => i !== 5)))
    assert.deepEqual(chamadas, [[grupo, [jid(1), jid(2), jid(3)], acao]])
    assert.deepEqual(resultados.slice(0, 2).map(r => r.value[0].status), ['200', '403'])
    assert.match(resultados[2].reason.message, /indeterminado/)
    assert.match(resultados[3].reason.message, /marcador rejeitado/)
    assert.match(resultados[4].reason.message, /Lease/)
  }
})

test('transporte interrompido não reenvia o lote marcado e identidade duplicada não inicia', async () => {
  const enviar = criarFilaMutacaoParticipantes(normalizarJid)
  let chamadas = 0
  const sock = { async groupParticipantsUpdate() {
    chamadas++
    throw new Error('interrupção após envio')
  } }
  const resultados = await Promise.allSettled([1, 2, 3, 3].map(i =>
    enviar(sock, grupo, jid(i), 'remove', () => assert.notEqual(i, 3), () => true)))
  assert.equal(chamadas, 1)
  assert.deepEqual(resultados.map(r => r.reason.message), [
    'interrupção após envio', 'interrupção após envio', 'Identidade repetida no lote.', 'Identidade repetida no lote.'
  ])
})
