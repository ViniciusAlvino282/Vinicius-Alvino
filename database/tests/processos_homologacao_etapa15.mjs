// Utilitários de subprocessos para ensaios descartáveis.
export function observarProcesso(p) {
  return new Promise(resolve => {
    let erro
    p.once('error', e => { erro = e })
    p.once('close', (codigo,sinal) => resolve({codigo,sinal,erro}))
  })
}

export async function aguardarComPrazo(promise, ms, contexto, aoExpirar=()=>{}) {
  let timer
  try {
    return await Promise.race([promise, new Promise((_,reject)=>{
      timer=setTimeout(()=>{
        const erro=new Error('Tempo limite: '+contexto)
        try { aoExpirar() } catch (causa) { erro.cause=causa }
        reject(erro)
      },ms)
    })])
  } finally { clearTimeout(timer) }
}

export async function encerrarProcesso(p, fim, {prazo=5000, prazoForcado=5000}={}) {
  if (!p.stdin.destroyed && !p.stdin.writableEnded) p.stdin.end()
  let resultado
  try { resultado=await aguardarComPrazo(fim,prazo,'encerramento de psql') }
  catch (erro) {
    p.kill('SIGKILL')
    try { await aguardarComPrazo(fim,prazoForcado,'encerramento forçado de psql') }
    catch (limpeza) { throw new AggregateError([erro,limpeza],'Processo não confirmou encerramento') }
    throw erro
  }
  if (resultado.erro) throw resultado.erro
  if (resultado.codigo!==0) throw new Error('psql encerrou sem sucesso: '+JSON.stringify(resultado))
  return resultado
}
