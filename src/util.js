// Utilitários pequenos compartilhados pelos scripts.

export function mascarar(telefone) {
  const d = String(telefone ?? '').replace(/\D/g, '')
  if (d.length < 7) return '***'
  return `${d.slice(0, 4)}${'*'.repeat(d.length - 6)}${d.slice(-2)}`
}

export function entre(min, max) {
  return Math.floor(min + Math.random() * (max - min + 1))
}

export function dormir(ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}
