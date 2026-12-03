// Pure fail-closed gate. No database or transport calls. Supplemental to preflight, not deployment authorization.
export function avaliarDrenagem(evidencia) {
 const bloqueios=[]
 const filas=['criacao','inclusao','remocao','notificacao']
 if(evidencia?.produtoresSuspensos!==true) bloqueios.push('produtores_nao_confirmados')
 if(evidencia?.consumidoresSuspensos!==true) bloqueios.push('consumidores_nao_confirmados')
 if(evidencia?.cronSuspenso!==true) bloqueios.push('cron_nao_confirmado')
 if(evidencia?.snapshotConsistente!==true) bloqueios.push('snapshot_nao_confirmado')
 for(const fila of filas){
  const f=evidencia?.filas?.[fila]
  if(!f){bloqueios.push(fila+':ausente');continue}
  for(const campo of ['leasesVigentes','leasesExpirados','emTransito','indeterminadas','pendentesSemTriagem','falhasSemTriagem']){
   if(!Number.isSafeInteger(f[campo])||f[campo]!==0) bloqueios.push(fila+':'+campo)
  }
 }
 return {autorizado:false,resultado:bloqueios.length?'BLOQUEADO':'DRENAGEM_COMPATIVEL',bloqueios}
}
