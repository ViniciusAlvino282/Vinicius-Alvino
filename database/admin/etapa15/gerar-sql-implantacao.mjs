// Gera candidatos offline; nunca conecta ao Supabase ou executa SQL.
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs'
import {resolve} from 'node:path'
import assert from 'node:assert/strict'
const out=process.argv[2]
assert.ok(out,'Informe diretorio de saida para revisao')
const substituir=(s,a,b)=>{assert.equal(s.split(a).length,2,'Marcador ausente ou duplicado: '+a);return s.replace(a,()=>b)}
const guard="DO $$ BEGIN\n IF current_database() <> 'postgres' OR current_user <> 'postgres' OR session_user <> 'postgres' OR (SELECT rolsuper FROM pg_roles WHERE rolname=current_user) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Identidade administrativa inesperada'; END IF;\n RAISE EXCEPTION 'CANDIDATO BLOQUEADO: validacao externa do projeto e autorizacao ainda nao implementadas';\nEND $$;"
const original="DO $$ BEGIN\n IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' OR current_user <> 'postgres' THEN RAISE EXCEPTION 'Somente laboratorio descartavel'; END IF;\nEND $$;"
const verificar="DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_auth_members WHERE roleid='magika_executor_notificacoes'::regrole AND member=current_user::regrole AND admin_option) THEN RAISE EXCEPTION 'Associacao administrativa original ausente'; END IF; END $$;"
const grant="GRANT magika_executor_notificacoes TO postgres WITH ADMIN FALSE, INHERIT TRUE, SET TRUE GRANTED BY postgres;"
const revoke="REVOKE magika_executor_notificacoes FROM postgres GRANTED BY postgres;"
mkdirSync(out,{recursive:true})
for(const modo of ['aplicar','reverter']){
 let sql=readFileSync(new URL('./candidata-seguranca-'+modo+'.sql',import.meta.url),'utf8').replace(/\r\n/g,'\n')
 sql=substituir(sql,original,guard)
 sql=sql.replaceAll("IF current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' THEN","IF current_database() <> 'postgres' THEN")
 if(modo==='aplicar'){
  const owner='ALTER FUNCTION public.gerar_notificacoes_automaticas() OWNER TO magika_executor_notificacoes;'
  const definer='ALTER FUNCTION public.gerar_notificacoes_automaticas() SECURITY DEFINER;'
  sql=substituir(sql,owner,verificar+'\n'+grant+'\n'+owner)
  sql=substituir(sql,definer,definer+'\n'+revoke)
 }else{
  const owner='ALTER FUNCTION public.gerar_notificacoes_automaticas() OWNER TO postgres;'
  sql=substituir(sql,owner,verificar+'\n'+grant+'\n'+owner+'\n'+revoke)
 }
 assert.ok(sql.includes("RAISE EXCEPTION 'CANDIDATO BLOQUEADO:"))
 assert.match(sql,/COMMIT;\s*$/)
 writeFileSync(resolve(out,modo+'.sql'),'-- REVISAO OFFLINE: BLOQUEADO PARA EXECUCAO. NAO REMOVER O GUARD.\n'+sql,{flag:'wx'})
}
console.log('[SUCESSO] Magika CRM | Revisão local | Administração do banco | 2 candidatos SQL gerados sem conexão ao banco.')
console.log('[BLOQUEADO] Liberação para produção: NO-GO.')
