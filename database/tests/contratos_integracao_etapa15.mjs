import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
const contratos=JSON.parse(readFileSync(new URL('../admin/etapa15/contratos-integracao.json',import.meta.url),'utf8'))
export async function verificarContratosIntegracao(client){
 assert.equal(contratos.length,31)
 assert.equal(new Set(contratos.map(c=>c.nome)).size,31)
 for(const c of contratos){
  const {rows}=await client.query(`SELECT p.oid::regprocedure::text AS assinatura,
    p.proargnames[1:p.pronargs] AS argumentos, ARRAY(SELECT format_type(p.proargtypes[i],NULL) FROM generate_series(0,p.pronargs-1) AS s(i) ORDER BY i) AS tipos_entrada, ARRAY(SELECT p.proargnames[i] FROM generate_subscripts(p.proargmodes,1) AS s(i) WHERE p.proargmodes[i] IN ('o','b','t') ORDER BY i) AS colunas, ARRAY(SELECT format_type(p.proallargtypes[i],NULL) FROM generate_subscripts(p.proargmodes,1) AS s(i) WHERE p.proargmodes[i] IN ('o','b','t') ORDER BY i) AS tipos_colunas, pg_get_function_result(p.oid) AS retorno, p.proretset AS conjunto, p.pronargs-p.pronargdefaults AS obrigatorios, pg_get_expr(p.proargdefaults,0) AS valores_padrao,
    has_function_privilege('magika_integracao',p.oid,'EXECUTE') AS permitido,
    has_function_privilege('anon',p.oid,'EXECUTE') OR has_function_privilege('authenticated',p.oid,'EXECUTE') OR has_function_privilege('service_role',p.oid,'EXECUTE') AS indevido
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname=$1`,[c.nome])
  const candidatos=rows.filter(r=>c.args.every(a=>r.argumentos?.includes(a)) &&
    r.argumentos.slice(0,r.obrigatorios).every(a=>c.args.includes(a)))
  assert.equal(candidatos.length,1,'Contrato ausente ou ambiguo: '+c.nome)
  const candidato=candidatos[0]
  assert.equal(rows.length,1,'Sobrecarga inesperada: '+c.nome)
  assert.deepEqual(candidato.argumentos,c.entrada.map(e=>e.nome),'Ordem e nomes de entrada: '+c.nome)
  assert.deepEqual(candidato.tipos_entrada,c.entrada.map(e=>e.tipo),'Tipos de entrada: '+c.nome)
  assert.equal(candidato.obrigatorios,c.entrada.filter(e=>!e.opcional).length,'Obrigatoriedade: '+c.nome)
  // Os defaults atuais são constantes SQL simples, sem vírgulas internas.
  // Comparação conservadora: expressão nova ou diferente exige revisão explícita.
  const esperados=c.entrada.filter(e=>e.opcional).map(e=>e.padrao)
  assert.ok(esperados.every(e=>typeof e==='string' && e.length>0),'Default nao inventariado: '+c.nome)
  const normalizar=v=>v.trim().replace(/^null(?=::)/i,'NULL')
  const atuais=candidato.valores_padrao==null?[]:candidato.valores_padrao.split(',').map(normalizar)
  assert.deepEqual(atuais,esperados.map(normalizar),'Valores padrao: '+c.nome)
  if(c.retorno==='table') {
   assert.equal(candidato.conjunto,true,'Retorno nao tabular: '+c.nome)
   assert.match(candidato.retorno,/^TABLE\(/i,'Retorno nao tabular: '+c.nome)
   assert.deepEqual(candidato.colunas,c.colunas,'Colunas de retorno: '+c.nome)
   assert.deepEqual(candidato.tipos_colunas,c.tipos_colunas,'Tipos das colunas: '+c.nome)
  } else {
   assert.equal(candidato.conjunto,false,'Retorno conjunto inesperado: '+c.nome)
   assert.equal(candidato.retorno,c.retorno,'Tipo de retorno: '+c.nome)
  }
  assert.equal(candidatos[0].permitido,true,'Sem EXECUTE: '+c.nome)
  assert.equal(candidatos[0].indevido,false,'EXECUTE indevido: '+c.nome)
 }
 console.log('OK 31 contratos: tipos, ordem, obrigatoriedade, retorno e ACL')
}
export async function auditarPapeisIntegracao(client){
 const {rows}=await client.query(`SELECT rolname,rolcanlogin,rolinherit,rolsuper,rolbypassrls,rolcreaterole,rolcreatedb,rolreplication
 FROM pg_roles WHERE rolname IN ('magika_integracao','magika_integracao_api') ORDER BY rolname`)
 assert.equal(rows.length,2)
 for(const {rolname,...atributos} of rows) assert.ok(Object.values(atributos).every(v=>v===false),'Papel privilegiado: '+rolname)
 const {rows:[r]}=await client.query(`SELECT
  has_schema_privilege('magika_integracao','integracao_privada','USAGE') AS privado,
  has_schema_privilege('magika_integracao','public','CREATE') AS criar,
  EXISTS(SELECT 1 FROM pg_auth_members m JOIN pg_roles p ON p.oid=m.member WHERE p.rolname IN ('magika_integracao','magika_integracao_api')) AS heranca,
  EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
   WHERE n.nspname IN ('public','magika_private','integracao_privada') AND c.relkind IN ('r','p','v','m','f')
   AND (has_table_privilege('magika_integracao',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
   OR has_any_column_privilege('magika_integracao',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))) AS tabelas`)
 assert.deepEqual(r,{privado:false,criar:false,heranca:false,tabelas:false})
 console.log('OK atributos, memberships e acessos diretos do papel tecnico')
}
