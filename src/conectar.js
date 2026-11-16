// Pareia o número (QR Code) e salva a sessão. Não envia nada.
// Uso: npm run conectar

import { createWhatsApp } from './whatsapp.js'

const wa = createWhatsApp({ onLoggedOut: () => process.exit(1) })
wa.start()

try {
  await wa.waitOpen(180000)
  console.log('Sessao salva. Aguardando a gravacao das credenciais...')
  await new Promise(r => setTimeout(r, 4000))
  wa.stop()
  console.log('Pronto. Nenhuma mensagem foi enviada.')
  process.exit(0)
} catch (erro) {
  console.error(erro.message)
  wa.stop()
  process.exit(1)
}
