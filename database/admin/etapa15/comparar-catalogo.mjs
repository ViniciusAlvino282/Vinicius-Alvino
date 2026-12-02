import assert from 'node:assert/strict'
import {readFileSync,readdirSync} from 'node:fs'

const fonte = new URL('../catalogo-crm-20261201/', import.meta.url)
const ler = arquivo => JSON.parse(readFileSync(new URL(arquivo, fonte), 'utf8').replace(/^\uFEFF/, ''))
const catalogo = Object.fromEntries(['schemas','relations','columns','constraints','indexes','triggers','policies','defaults']
  .map(tipo => [tipo, ler(tipo+'.json')]))
catalogo.functions = readdirSync(fonte).filter(arquivo => /^functions-\d+\.json$/.test(arquivo)).sort().flatMap(ler)

const schema = "n.nspname in ('public','magika_private')"
function entradasAcl(acl) {
  if (!acl) return []
  return acl.slice(1,-1).split(',').map(entrada => {
    const partes = /^([a-z_0-9]*)=([a-zA-Z]*)(?:\/([a-z_0-9]+))$/.exec(entrada)
    assert.ok(partes, 'ACL fora do formato do catálogo: '+entrada)
    const [,destino,direitos,origem] = partes
    return {destino,direitos,origem}
  })
}

const criterios = {
  schemas: [`SELECT nspname,pg_get_userbyid(nspowner) owner,nspacl::text acl FROM pg_namespace n WHERE ${schema}`,['nspname']],
  relations: [`SELECT nspname,relname,relkind,pg_get_userbyid(relowner) owner,relacl::text acl,relrowsecurity,
    relforcerowsecurity,reloptions,CASE WHEN relkind='v' THEN pg_get_viewdef(c.oid,true) END viewdef
    FROM pg_class c JOIN pg_namespace n ON n.oid=relnamespace WHERE ${schema} AND relkind IN ('r','v')`,['nspname','relname']],
  columns: [`SELECT nspname,relname,attnum,attname,format_type(atttypid,atttypmod) tipo,attnotnull,attidentity,attgenerated,
    attacl::text acl,pg_get_expr(adbin,adrelid) default_expr FROM pg_attribute a JOIN pg_class c ON c.oid=attrelid
    JOIN pg_namespace n ON n.oid=relnamespace LEFT JOIN pg_attrdef d ON d.adrelid=attrelid AND d.adnum=attnum
    WHERE ${schema} AND relkind IN ('r','v') AND attnum>0 AND NOT attisdropped`,['nspname','relname','attnum']],
  constraints: [`SELECT nspname,relname,conname,pg_get_constraintdef(k.oid,true) definition,convalidated
    FROM pg_constraint k JOIN pg_class c ON c.oid=conrelid JOIN pg_namespace n ON n.oid=relnamespace
    WHERE ${schema}`,['nspname','relname','conname']],
  indexes: [`SELECT schemaname,tablename,indexname,indexdef FROM pg_indexes
    WHERE schemaname IN ('public','magika_private')`,['schemaname','tablename','indexname']],
  triggers: [`SELECT nspname,relname,tgname,pg_get_triggerdef(t.oid,true) definition,tgenabled
    FROM pg_trigger t JOIN pg_class c ON c.oid=tgrelid JOIN pg_namespace n ON n.oid=relnamespace
    WHERE ${schema} AND NOT tgisinternal`,['nspname','relname','tgname']],
  functions: [`SELECT nspname,proname,pg_get_function_identity_arguments(p.oid) args,pg_get_userbyid(proowner) owner,
    proacl::text acl,pg_get_functiondef(p.oid) definition FROM pg_proc p JOIN pg_namespace n ON n.oid=pronamespace
    WHERE ${schema}`,['nspname','proname','args']],
  defaults: [`SELECT nspname,pg_get_userbyid(defaclrole) owner,defaclobjtype,defaclacl::text acl
    FROM pg_default_acl JOIN pg_namespace n ON n.oid=defaclnamespace WHERE ${schema}`,['nspname','owner','defaclobjtype']],
  policies: [`SELECT schemaname,tablename,policyname,cmd,roles::text[] roles,qual,with_check,permissive FROM pg_policies WHERE schemaname IN ('public','magika_private')`,
    ['schemaname','tablename','policyname']]
}

function valorComparavel(campo, valor) {
  if (campo === 'roles' && Array.isArray(valor)) return [...valor].sort()
  if (campo === 'acl') return valor === null ? null : entradasAcl(valor).sort((a,b)=>a.destino.localeCompare(b.destino))
  return typeof valor === 'string' ? valor.replaceAll('\r\n','\n').trim() : valor
}

async function comparar(client) {
  const divergencias = []
  for (const [tipo,[consulta,chave]] of Object.entries(criterios)) {
    const id = r => chave.map(c=>r[c]).join('/')
    const { rows } = await client.query(consulta)
    const obtidos = new Map(rows.map(r=>[id(r),r]))
    for (const esperado of catalogo[tipo]) {
      const real = obtidos.get(id(esperado))
      obtidos.delete(id(esperado))
      if (!real) { divergencias.push([tipo,id(esperado),'ausente']); continue }
      const campos = tipo === 'policies' ? ['cmd','roles','qual','with_check','permissive'] : Object.keys(esperado)
      for (const campo of campos) {
        const a = valorComparavel(campo,esperado[campo]), b = valorComparavel(campo,real[campo])
        if (JSON.stringify(a) !== JSON.stringify(b)) {
          divergencias.push([tipo,id(esperado),campo, String(esperado[campo]).slice(0,140),String(real[campo]).slice(0,140)])
        }
      }
    }
    for (const extra of obtidos.keys()) divergencias.push([tipo,extra,'extra'])
    console.log(tipo,rows.length)
  }
  if (divergencias.length) {
    console.error('Divergências:',divergencias.length,JSON.stringify(divergencias.slice(0,25),null,2))
    throw Error('Catálogo reconstruído diverge da extração')
  }
  console.log('Equivalência estrutural confirmada nos campos exportados.')
}


export {catalogo,criterios,entradasAcl,valorComparavel,comparar}
