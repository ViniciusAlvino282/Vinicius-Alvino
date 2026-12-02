// Matriz remota de referencia: somente metadados, sem dados comerciais.
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
const roles=['anon','authenticated','authenticator','service_role','postgres']
const ler=n=>JSON.parse(readFileSync(new URL('./privilegios-remotos-'+n+'.json',import.meta.url),'utf8'))
const filtro="r.rolname IN ('anon','authenticated','authenticator','service_role','postgres')"
const schemas="n.nspname IN ('public','magika_private')"
export const consultas={
 relacoes:[`SELECT r.rolname,n.nspname,c.relname,array_agg(p.priv ORDER BY p.priv) FILTER (WHERE has_table_privilege(r.oid,c.oid,p.priv)) direitos FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p(priv) WHERE ${filtro} AND ${schemas} AND c.relkind IN ('r','v') GROUP BY 1,2,3 ORDER BY 1,2,3`,['rolname','nspname','relname'],185],
 colunas:[`SELECT r.rolname,n.nspname,c.relname,a.attname,array_agg(p.priv ORDER BY p.priv) FILTER (WHERE has_column_privilege(r.oid,c.oid,a.attnum,p.priv)) direitos FROM pg_roles r CROSS JOIN pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace JOIN pg_attribute a ON a.attrelid=c.oid CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','REFERENCES']) p(priv) WHERE ${filtro} AND ${schemas} AND c.relkind IN ('r','v') AND a.attnum>0 AND NOT a.attisdropped GROUP BY 1,2,3,4 ORDER BY 1,2,3,4`,['rolname','nspname','relname','attname'],1875],
 funcoes:[`SELECT r.rolname,n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) args,has_function_privilege(r.oid,p.oid,'EXECUTE') permitido FROM pg_roles r CROSS JOIN pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE ${filtro} AND ${schemas} ORDER BY 1,2,3,4`,['rolname','nspname','proname','args'],455],
 schemas:[`SELECT r.rolname,n.nspname,array_agg(p.priv ORDER BY p.priv) FILTER (WHERE has_schema_privilege(r.oid,n.oid,p.priv)) direitos FROM pg_roles r CROSS JOIN pg_namespace n CROSS JOIN unnest(ARRAY['USAGE','CREATE']) p(priv) WHERE ${filtro} AND ${schemas} GROUP BY 1,2 ORDER BY 1,2`,['rolname','nspname'],10],
 membros:["SELECT pg_get_userbyid(roleid) papel,pg_get_userbyid(member) membro,pg_get_userbyid(grantor) origem,admin_option,inherit_option,set_option FROM pg_auth_members WHERE pg_get_userbyid(member) IN ('postgres','anon','authenticated','service_role','authenticator') ORDER BY 1,2,3",['papel','membro','origem'],12]
}
export const referencia=Object.fromEntries(Object.keys(consultas).map(k=>[k,k==='colunas'?roles.flatMap(r=>ler('colunas-'+r)):ler(k)]))
function mapa(rows,chaves){
 const m=new Map()
 for(const r of rows){
  const id=JSON.stringify(chaves.map(k=>{assert.ok(Object.hasOwn(r,k),'Chave ausente: '+k);return r[k]}))
  assert.ok(!m.has(id),'Chave duplicada: '+id)
  m.set(id,Object.fromEntries(Object.keys(r).sort().map(k=>[k,Array.isArray(r[k])?[...r[k]].sort():r[k]])))
 }
 return m
}
export async function compararPrivilegios(client){
 let total=0
 const divergencias=[]
 for(const [tipo,[sql,chaves,quantidade]] of Object.entries(consultas)){
  assert.equal(referencia[tipo].length,quantidade,'Referencia incompleta: '+tipo)
  const esperado=mapa(referencia[tipo],chaves)
  const real=mapa((await client.query(sql)).rows,chaves)
  for(const [id,r] of esperado){
   if(!real.has(id)) divergencias.push([tipo,id,'ausente'])
   else if(JSON.stringify(r)!==JSON.stringify(real.get(id))) divergencias.push([tipo,id,'alterado'])
   real.delete(id)
  }
  for(const id of real.keys())divergencias.push([tipo,id,'extra'])
  total+=quantidade
 }
 if(divergencias.length)throw Error('Privilegios efetivos divergentes: '+JSON.stringify(divergencias.slice(0,25))+'; total='+divergencias.length)
 assert.equal(total,2537)
 return {total,divergencias:0}
}
