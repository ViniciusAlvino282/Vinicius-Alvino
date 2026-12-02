import { isAbsolute } from 'node:path'

const uuid=/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i
const segredo=/^[0-9a-f]{64}$/
const semMutacao=new Set(['aguardando_aluno','grupo_existente','sem_operacao','processando','aguardando_reagendamento','tentativas_esgotadas','falhas_internas_esgotadas'])

export async function executarWorkerIntegracaoCli(acao, ambiente, opcoes) {
 try {
  const execucaoId=ambiente.INTEGRACAO_EXECUCAO_ID
  if (!uuid.test(execucaoId??'') || ambiente.WA_AUTH_DIR || ambiente.WORKER_CONFIRMA_PRODUCAO==='SIM' ||
      ambiente.WA_DEDICADO_CONFIRMADO==='SIM' || ambiente.WA_PESSOAL_AUTORIZADO==='SIM') {
   throw new Error('Contexto de integração incompatível.')
  }
  const contexto={ambiente,execucaoId:execucaoId.toLowerCase(),...opcoes}
  if ('operacaoId' in opcoes || 'turmaId' in opcoes) {
   const porta=Number(ambiente.INTEGRACAO_TRANSPORTE_PORTA)
   const token=ambiente.INTEGRACAO_TRANSPORTE_TOKEN
   if(!Number.isInteger(porta)||porta<1||porta>65535||!segredo.test(token??''))throw new Error('Transporte sintético inválido.')
   contexto.transporte={porta,token}
  }
  if ('turmaId' in opcoes) {
   const diretorio=ambiente.INTEGRACAO_JOURNAL_DIR??''
   const namespaceId=ambiente.INTEGRACAO_NAMESPACE_ID??''
   const chave=ambiente.INTEGRACAO_JOURNAL_KEY??''
   const conta=ambiente.INTEGRACAO_CONTA_SIMULADA??''
   if(!isAbsolute(diretorio)||!uuid.test(namespaceId)||!segredo.test(chave)||!/^\d{8,15}@s\.whatsapp\.net$/.test(conta)) {
    throw new Error('Configuração sintética da criação inválida.')
   }
   contexto.journal={diretorio,namespaceId,chave,conta}
  }
  const resultado=await acao(contexto)
  if (resultado.status==='indeterminada'||resultado.status==='grupo_criado') {
   console.log('INTEGRACAO registrada para reconciliação.')
   process.exitCode=2
  } else if (semMutacao.has(resultado.status)) {
   console.log('INTEGRACAO concluída sem nova mutação.')
  } else if (Number.isInteger(resultado.enviadas)&&resultado.interrompidas===0) {
   console.log('INTEGRACAO de notificações concluída.')
  } else {
   throw new Error('Resultado de integração incompleto.')
  }
 } catch {
  console.error('INTEGRACAO bloqueada ou incompleta. Verifique a configuração e o estado no laboratório.')
  process.exitCode=1
 }
}
