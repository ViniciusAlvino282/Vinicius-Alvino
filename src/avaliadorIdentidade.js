const dddsBrasileiros = new Set([
  '11', '12', '13', '14', '15', '16', '17', '18', '19',
  '21', '22', '24', '27', '28',
  '31', '32', '33', '34', '35', '37', '38',
  '41', '42', '43', '44', '45', '46', '47', '48', '49',
  '51', '53', '54', '55',
  '61', '62', '63', '64', '65', '66', '67', '68', '69',
  '71', '73', '74', '75', '77', '79',
  '81', '82', '83', '84', '85', '86', '87', '88', '89',
  '91', '92', '93', '94', '95', '96', '97', '98', '99'
])

export function temPadraoNonoDigito(pnSessao, autorizado) {
  if (typeof pnSessao !== 'string' || pnSessao.length !== 12) return false
  const partes = /^55(\d{2})(\d{8})$/.exec(pnSessao)
  if (!partes) return false

  const [, ddd, numeroLocal] = partes
  return dddsBrasileiros.has(ddd) && autorizado === `55${ddd}9${numeroLocal}`
}

export const ESTADOS = Object.freeze({
  CONFIRMADA: 'confirmada',
  CONSISTENTE_NAO_AUTORIZADA: 'consistente_nao_autorizada',
  INCONCLUSIVA: 'inconclusiva',
  DIVERGENTE: 'divergente'
})

function pnValido(valor) {
  return typeof valor === 'string' && /^\d{11,15}$/.test(valor)
}

function lidValido(valor) {
  return typeof valor === 'string' && /^\d+$/.test(valor)
}

function resultado(estado, motivo) {
  return Object.freeze({ estado, motivo, autorizaWorkers: false })
}

// Recebe apenas identificadores normalizados pelo adaptador.
export function avaliarIdentidade(snapshot = {}) {
  const { pnAutorizado, pnSessao, lidSessao, consulta } = snapshot
  if (!pnValido(pnAutorizado) || !pnValido(pnSessao)) {
    return resultado(ESTADOS.INCONCLUSIVA, 'pn_invalido')
  }
  if (pnSessao === pnAutorizado) {
    return resultado(ESTADOS.CONFIRMADA, 'pn_sessao_exato')
  }
  if (!temPadraoNonoDigito(pnSessao, pnAutorizado)) {
    return resultado(ESTADOS.DIVERGENTE, 'pn_sessao_divergente')
  }
  if (consulta?.status === 'timeout' || consulta?.status === 'obsoleta') {
    return resultado(ESTADOS.INCONCLUSIVA, 'consulta_indisponivel')
  }
  if (consulta?.status !== 'positiva_unica' || !pnValido(consulta.pnRetornado) ||
      !lidValido(consulta.lidRetornado) || !lidValido(lidSessao)) {
    return resultado(ESTADOS.INCONCLUSIVA, 'evidencia_incompleta')
  }
  if (lidSessao !== consulta.lidRetornado) {
    return resultado(ESTADOS.DIVERGENTE, 'lid_divergente')
  }
  if (consulta.pnRetornado !== pnAutorizado && consulta.pnRetornado !== pnSessao) {
    return resultado(ESTADOS.INCONCLUSIVA, 'pn_consulta_nao_admissivel')
  }
  return resultado(ESTADOS.CONSISTENTE_NAO_AUTORIZADA, 'nono_digito_lid_coincidente')
}

