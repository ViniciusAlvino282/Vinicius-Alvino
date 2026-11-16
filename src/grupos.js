// Lista os grupos do número conectado e, opcionalmente, os participantes de um grupo.
// SOMENTE LEITURA: não envia mensagem, não adiciona nem remove ninguém.
//
// Uso:
//   npm run grupos                          -> lista os grupos (nome, id, nº de participantes)
//   npm run grupos -- "Turma Maio"          -> participantes dos grupos cujo nome contém o texto
//   npm run grupos -- 1203630...@g.us       -> participantes de um grupo pelo id
//   Opções: --completo (mostra telefones inteiros)  --json=saida/participantes.json

import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import { createWhatsApp } from './whatsapp.js'
import { mascarar } from './util.js'

const args = process.argv.slice(2)
const completo = args.includes('--completo')
const jsonArg = args.find(a => a.startsWith('--json='))
const arquivoJson = jsonArg?.slice('--json='.length)
const filtro = args.find(a => !a.startsWith('--'))

function telefoneDe(p) {
  // Dependendo da versão/grupo, o id pode vir como @lid; o número real, quando
  // disponível, aparece em phoneNumber/jid.
  for (const c of [p.phoneNumber, p.jid, p.id]) {
    if (typeof c === 'string' && c.endsWith('@s.whatsapp.net')) {
      return c.split('@')[0].split(':')[0]
    }
  }
  return null
}

const wa = createWhatsApp({ onLoggedOut: () => process.exit(1) })
wa.start()

try {
  await wa.waitOpen(120000)
  // pequena pausa para a sincronização inicial terminar
  await new Promise(r => setTimeout(r, 2000))

  const todos = await wa.socket().groupFetchAllParticipating()
  let grupos = Object.values(todos)

  if (!filtro) {
    grupos.sort((a, b) => (a.subject || '').localeCompare(b.subject || ''))
    console.log(`\n${grupos.length} grupos encontrados:\n`)
    for (const g of grupos) {
      console.log(`${String(g.participants.length).padStart(4)}  ${g.subject}  [${g.id}]`)
    }
    console.log('\nPara ver os participantes: npm run grupos -- "parte do nome"')
  } else {
    const f = filtro.toLowerCase()
    grupos = grupos.filter(g => g.id === filtro || (g.subject || '').toLowerCase().includes(f))

    if (!grupos.length) console.log('Nenhum grupo encontrado com esse filtro.')

    const saida = []
    for (const g of grupos) {
      const lista = g.participants.map(p => ({
        id: p.id,
        lid: p.lid ?? (p.id?.endsWith('@lid') ? p.id : null),
        telefone: telefoneDe(p),
        admin: p.admin ?? null
      }))

      const semTelefone = lista.filter(p => !p.telefone).length
      console.log(`\n=== ${g.subject} [${g.id}] - ${lista.length} participantes ===`)
      for (const p of lista) {
        const tel = p.telefone ? (completo ? p.telefone : mascarar(p.telefone)) : '(sem telefone: so @lid)'
        console.log(`${tel}${p.admin ? `  [${p.admin}]` : ''}`)
      }
      console.log(`\nResumo: ${lista.length - semTelefone} com telefone visivel | ${semTelefone} so com @lid`)
      if (semTelefone) {
        console.log('Participantes so com @lid dificultam o cruzamento com o cadastro de alunos.')
      }

      saida.push({ grupo_id: g.id, nome: g.subject, participantes: lista })
    }

    if (arquivoJson && saida.length) {
      mkdirSync(dirname(arquivoJson), { recursive: true })
      writeFileSync(arquivoJson, JSON.stringify(saida, null, 2))
      console.log(`\nSalvo em ${arquivoJson} (contem telefones: nao versione este arquivo).`)
    }
  }
} catch (erro) {
  console.error('Erro:', erro.message)
  process.exitCode = 1
} finally {
  wa.stop()
  process.exit(process.exitCode ?? 0)
}