// Diagnostico de pareamento POC: nao envia mensagens, nao cria grupos e nao altera participantes.
import makeWASocket, { useMultiFileAuthState, fetchLatestBaileysVersion, DisconnectReason } from '@whiskeysockets/baileys'
import qrcode from 'qrcode-terminal'
import pino from 'pino'
import { resolve, isAbsolute } from 'node:path'
import { mkdir } from 'node:fs/promises'

const expected = (process.env.WA_POC_NUMERO_AUTORIZADO || '').replace(/\D/g, '')
if (!/^\d{11,15}$/.test(expected)) throw new Error('Defina WA_POC_NUMERO_AUTORIZADO com DDI e DDD.')
if (process.env.WA_POC_AUTORIZO_VINCULO !== 'SIM') throw new Error('Defina WA_POC_AUTORIZO_VINCULO=SIM para autorizar somente o pareamento.')
const authDir = process.env.WA_AUTH_DIR || resolve('.wa-poc-session')
if (!isAbsolute(authDir)) throw new Error('WA_AUTH_DIR deve ser absoluto.')
if (resolve(authDir) === resolve('auth_info_baileys')) throw new Error('Use uma pasta isolada, diferente da sessao operacional.')
await mkdir(authDir, { recursive: true })
const { state, saveCreds } = await useMultiFileAuthState(authDir)
let version
try { ({version} = await fetchLatestBaileysVersion()) } catch { /* versao padrao */ }
const sock = makeWASocket({
  ...(version && {version}),
  auth: state,
  logger: pino({level:'silent'}),
  markOnlineOnConnect:false,
  syncFullHistory:false
})
let finished = false
const timeout = setTimeout(()=>finish(1,'Tempo limite de 120 segundos atingido.'),120000)
function finish(code,message) {
  if (finished) return
  finished = true
  clearTimeout(timeout)
  console.log(message)
  try { sock.end(undefined) } catch {}
  process.exitCode = code
  setTimeout(()=>process.exit(code),350).unref()
}
process.once('SIGINT',()=>finish(130,'Interrompido pelo operador.'))
sock.ev.on('creds.update',saveCreds)
sock.ev.on('connection.update',({connection,qr,lastDisconnect})=>{
  if(finished)return
  if(qr) {
    console.log('No celular: WhatsApp > Aparelhos conectados > Vincular aparelho. Leia o QR abaixo.')
    qrcode.generate(qr,{small:true})
  }
  if(connection==='open'){
    const id = sock.user?.id || ''
    const digits = id.split('@')[0].split(':')[0].replace(/\D/g,'')
    const match = digits === expected
    const masked = digits ? digits.slice(0,4)+'*'.repeat(Math.max(0,digits.length-6))+digits.slice(-2) : '[indisponivel]'
    console.log('Identificador de sessao (mascarado):',masked)
    if(match)finish(0,'Identidade correspondente ao numero autorizado. Sessao POC autenticada; nenhuma automacao executada.')
    else finish(2,'Nao foi possivel confirmar a identidade pelo identificador da sessao. Nao autorize workers. Pode ser necessario verificar mapeamento LID/PN.')
  }
  if(connection==='close'){
    const code=lastDisconnect?.error?.output?.statusCode
    finish(1,code===DisconnectReason.restartRequired
      ? 'WhatsApp solicitou reinicio apos QR. Execute o diagnostico novamente para verificar a identidade.'
      : 'Conexao encerrada (codigo '+(code??'desconhecido')+'). Nenhum worker foi executado.')
  }
})
