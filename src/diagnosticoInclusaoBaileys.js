function codigoSeguro(valor) {
  if (typeof valor !== 'number' && typeof valor !== 'string') return null
  const codigo = String(valor)
  return /^[1-5]\d{2}$/.test(codigo) ? Number(codigo) : null
}

export function resumirErroInclusao(erro) {
  const capacidade = erro?.codigo === 'capacidade_grupo_whatsapp'
  return {
    categoria: capacidade ? 'capacidade_grupo_whatsapp' :
      erro?.message === 'bad-request' ? 'bad_request' : 'erro_sem_classificacao',
    codigo_whatsapp: erro?.isBoom === true ? codigoSeguro(erro.data) : null
  }
}

export function resumirRetornoBaileys(retorno) {
  if (!Array.isArray(retorno)) {
    return { formato_retorno: typeof retorno, retorno_valido: false }
  }

  return {
    formato_retorno: 'array',
    retorno_valido: true,
    quantidade: retorno.length,
    detalhes: retorno.slice(0, 20).map(item => ({
      status: codigoSeguro(item?.status),
      codigo_whatsapp: codigoSeguro(item?.content?.attrs?.error ?? item?.content?.attrs?.code)
    }))
  }
}

// Para uma inclusão individual, exige exatamente um item de retorno.
// Somente status 200, sem indicação de erro, é aceito como sucesso inicial.
// A confirmação definitiva depende da consulta posterior dos participantes.
export function identificarResultadoBaileys(retorno) {
  if (!Array.isArray(retorno) || retorno.length !== 1) {
    return { confirmado: false, motivo: 'quantidade_resultados_inesperada' }
  }

  const item = retorno[0]
  if (!item || typeof item !== 'object' || Array.isArray(item)) {
    return { confirmado: false, motivo: 'resultado_invalido' }
  }

  const erroInformado = item.content?.attrs?.error ?? item.content?.attrs?.code ?? null
  if (codigoSeguro(item.status) !== 200 || erroInformado !== null) {
    return { confirmado: false, motivo: 'baileys_nao_confirmou_inclusao' }
  }

  return { confirmado: true, motivo: 'aguardando_consulta_posterior' }
}
