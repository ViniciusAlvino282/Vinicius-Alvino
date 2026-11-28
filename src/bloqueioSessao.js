import { spawn } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { constants } from 'node:fs'
import { link, lstat, open, realpath, statfs, unlink, writeFile } from 'node:fs/promises'
import { join } from 'node:path'

const EXLOCK_WINDOWS = 0x10000000 // UV_FS_O_EXLOCK no libuv para Windows.
// ext, XFS, Btrfs, OverlayFS e tmpfs. Volumes fora da lista falham fechados.
const sistemasLocaisLinux = new Set([0xef53, 0x58465342, 0x9123683e, 0x794c7630, 0x01021994])
const formato = 'magika-session-lock:v1:' + (process.platform === 'win32' ? 'share-exclusive' : 'flock') + '\n'

export class ErroBloqueioSessao extends Error {}

async function prepararArquivo(caminho) {
  try {
    return await lstat(caminho)
  } catch (erro) {
    if (erro.code !== 'ENOENT') throw erro
  }

  // Publica um arquivo completo em uma ?nica opera??o, sem substituir o existente.
  const temporario = caminho + '.' + randomUUID() + '.tmp'
  await writeFile(temporario, formato, { flag: 'wx', mode: 0o600 })
  try {
    await link(temporario, caminho)
  } catch (erro) {
    if (erro.code !== 'EEXIST') throw erro
  } finally {
    await unlink(temporario)
  }
  return lstat(caminho)
}

function adquirirFlock(fd) {
  return new Promise((resolve, reject) => {
    // fd 3 e o descritor herdado do Node. O lock continua no Node apos a saida do flock.
    const child = spawn('/usr/bin/flock', ['-n', '-E', '42', '3'], {
      stdio: ['ignore', 'ignore', 'ignore', fd]
    })
    child.once('error', reject)
    child.once('close', code => {
      if (code === 0) resolve()
      else if (code === 42) reject(new ErroBloqueioSessao('Sessao WhatsApp ocupada por outro processo.'))
      else reject(new ErroBloqueioSessao('Nao foi possivel comprovar a exclusividade com flock.'))
    })
  })
}

async function verificarExclusividadeWindows(caminho) {
  let segundo
  try {
    segundo = await open(caminho, constants.O_RDONLY)
  } catch (erro) {
    if (['EBUSY', 'EACCES', 'EPERM'].includes(erro.code)) return
    throw erro
  }
  await segundo.close()
  throw new ErroBloqueioSessao('O runtime ou volume nao aplicou o bloqueio exclusivo da sessao.')
}

export async function bloquearSessao(pasta) {
  let arquivo
  try {
    const canonico = await realpath(pasta)
    const caminho = join(canonico, '.magika-session.lock')
    const windows = process.platform === 'win32'
    if (!windows && (process.platform !== 'linux' || !sistemasLocaisLinux.has((await statfs(canonico)).type >>> 0))) {
      throw new ErroBloqueioSessao('Volume sem garantia de bloqueio nativo da sessao WhatsApp.')
    }
    if (windows && canonico.startsWith('\\\\')) {
      throw new ErroBloqueioSessao('A sessao WhatsApp exige um volume Windows local.')
    }

    const entrada = await prepararArquivo(caminho)
    if (!entrada.isFile() || entrada.size !== Buffer.byteLength(formato)) {
      throw new ErroBloqueioSessao('Bloqueio de sessao legado ou invalido preservado. Verifique o titular antes da migracao.')
    }
    arquivo = await open(caminho, constants.O_RDWR | (windows ? EXLOCK_WINDOWS : constants.O_NOFOLLOW | constants.O_NONBLOCK))
    if (windows) await verificarExclusividadeWindows(caminho)
    else await adquirirFlock(arquivo.fd)
    const atual = await arquivo.stat()
    const publicado = windows ? entrada : await lstat(caminho)
    if (!atual.isFile() || !publicado.isFile() ||
        entrada.dev !== atual.dev || entrada.ino !== atual.ino ||
        publicado.dev !== atual.dev || publicado.ino !== atual.ino ||
        atual.size !== Buffer.byteLength(formato) || await arquivo.readFile('utf8') !== formato) {
      throw new ErroBloqueioSessao('Identidade ou formato do bloqueio de sessao divergente. Arquivo preservado.')
    }

    // Fechar apenas este handle libera o lock. O inode e o protocolo ficam no disco.
    let liberacao
    return () => { liberacao ??= arquivo.close(); return liberacao }
  } catch (erro) {
    await arquivo?.close()
    if (erro instanceof ErroBloqueioSessao) throw erro
    if (['EBUSY', 'EACCES', 'EPERM'].includes(erro.code)) {
      throw new ErroBloqueioSessao('Sessao WhatsApp ocupada ou exclusividade nao comprovada.')
    }
    throw new ErroBloqueioSessao('Nao foi possivel comprovar a exclusividade da sessao WhatsApp. Verifique o volume e o bloqueio.')
  }
}
