import assert from 'node:assert/strict'
import { randomBytes } from 'node:crypto'

// Ciclo de vida exclusivo de PostgreSQL 17 sintetico. Nunca remover por prefixo.
export function recursosPostgresDescartavel(docker,container) {
 assert.match(container,/^magika-(?:catalogo|restore)-[a-f0-9]{10}$/)
 const volume=container+'-pgdata'
 const chave='org.magika.lab.execucao'
 const token=randomBytes(16).toString('hex')
 const listarContainer=()=>docker(['ps','-a','--filter','name=^/'+container+'$','--format','{{.Names}}']).trim().split(/\r?\n/).includes(container)
 const listarVolume=()=>docker(['volume','ls','--format','{{.Name}}']).trim().split(/\r?\n/).includes(volume)
 const etiqueta=chave+'='+token
 const valorContainer=()=>docker(['inspect','--format','{{index .Config.Labels "'+chave+'"}}',container]).trim()
 const valorVolume=()=>docker(['volume','inspect','--format','{{index .Labels "'+chave+'"}}',volume]).trim()
 let tentativa=false
 let criado=false
 return {
  iniciar(args=[]){
   assert.ok(!tentativa,'Reutilizacao de identidade descartavel')
   assert.ok(!listarContainer()&&!listarVolume(),'Identidade descartavel ja existe')
   tentativa=true
   docker(['volume','create','--label',etiqueta,volume])
   assert.equal(valorVolume(),token,'Volume sem propriedade comprovada')
   criado=true
   console.log('LAB recurso volume='+volume+' execucao='+token)
   // Remocao explicita: --rm pode remover o container entre ps e inspect apos stop.
   docker(['run','--detach','--name',container,'--label',etiqueta,
    '--mount','type=volume,source='+volume+',target=/var/lib/postgresql/data',
    '-e','POSTGRES_HOST_AUTH_METHOD=trust',...args,'postgres:17'])
   assert.equal(valorContainer(),token,'Container sem propriedade comprovada')
   console.log('LAB recurso container='+container+' execucao='+token)
  },
  limpar(){
   if(!tentativa)return
   if(listarContainer()){
    assert.equal(valorContainer(),token,'Recusa de remover container de terceiros')
    docker(['stop',container])
    assert.equal(valorContainer(),token,'Recusa de remover container de terceiros apos stop')
    docker(['rm',container])
   }
   assert.ok(!listarContainer(),'Container descartavel residual')
   if(listarVolume()){
    assert.equal(valorVolume(),token,'Recusa de remover volume de terceiros')
    docker(['volume','rm',volume])
   }
   assert.ok(!listarVolume(),'Volume descartavel residual')
   if(criado)console.log('OK limpeza LAB container='+container+' volume='+volume)
  }
 }
}
