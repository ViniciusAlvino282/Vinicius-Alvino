import { realpathSync, statSync } from 'node:fs'

import { isAbsolute, relative, resolve, sep } from 'node:path'
import { comporNomeCriacao, criarJournalCriacao, gerarReferenciaCriacao } from './journalCriacaoGrupo.js'

export function journalOperacional(ambiente) {
  const diretorio = process.env.WA_CRIACAO_JOURNAL_DIR
  const auth = process.env.WA_AUTH_DIR
  if (!isAbsolute(diretorio || '') || !isAbsolute(auth || '')) throw new Error('Diretorios absolutos obrigatorios.')
  const rel = relative(realpathSync(resolve(auth)), realpathSync(resolve(diretorio)))
  if (!rel || (rel !== '..' && !rel.startsWith('..' + sep) && !isAbsolute(rel))) {
    throw new Error('Journal deve ficar fora da sessao.')
  }
  if (!statSync(diretorio).isDirectory()) throw new Error('Pasta do journal precisa existir.')
  return criarJournalCriacao({ diretorio, ambiente, chave: process.env.WA_CRIACAO_JOURNAL_HMAC })
}

export function criarCorrelacaoOperacional({ supabase, workerId, ambiente, adapter }) {
  const journal = journalOperacional(ambiente)
  return {
    gravar: journal.gravar,
    async preparar({ operacaoId, turmaId, leaseToken, nome }) {
      const conta = adapter.contaCriacao()
      if (!conta) throw new Error('Conta autorizada sem PN confirmado.')
      const { data: operacao, error: erroLeitura } = await supabase.rpc('consultar_correlacao_criacao_worker', {
        p_operacao_id: operacaoId, p_worker_id: workerId, p_lease_token: leaseToken
      })
      if (erroLeitura || !operacao) throw new Error('Operacao de criacao indisponivel.')
      for (let tentativa = 0; tentativa < 4; tentativa++) {
        const referencia = operacao.referencia_criacao ?? gerarReferenciaCriacao()
        const enviado = operacao.nome_enviado ?? comporNomeCriacao(nome, referencia)
        const { data, error } = await supabase.rpc('preparar_correlacao_criacao_whatsapp', {
          p_operacao_id: operacaoId, p_worker_id: workerId, p_lease_token: leaseToken,
          p_referencia: referencia, p_nome: enviado, p_conta: conta, p_ambiente: ambiente
        })
        if (error || (data !== 'preparado' && data !== 'colisao')) throw new Error('Correlacao nao persistida.')
        if (data === 'preparado') return { operacaoId, turmaId, referencia, nome: enviado, conta }
      }
      throw new Error('Nao foi possivel reservar referencia unica.')
    }
  }
}
