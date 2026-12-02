// Inventario suplementar coletado dentro da mesma transacao read only.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const digest = linhas => createHash('sha256').update(JSON.stringify(linhas)).digest('hex')
const schemas = "'public','magika_private','integracao_privada'"
const consultas = {
  schemas: `select nspname,pg_get_userbyid(nspowner) dono,nspacl::text acl
    from pg_namespace where nspname in (${schemas}) order by nspname`,
  papeis: `select rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolbypassrls
    from pg_roles where rolname in ('postgres','anon','authenticated','service_role','authenticator','supabase_auth_admin')
      or rolname like 'magika_%' order by rolname`,
  memberships: `select p.rolname papel,m.rolname membro,g.rolname concedente,admin_option,inherit_option,set_option
    from pg_auth_members a join pg_roles p on p.oid=a.roleid join pg_roles m on m.oid=a.member
    join pg_roles g on g.oid=a.grantor
    where p.rolname like 'magika_%' or m.rolname like 'magika_%'
      or p.rolname in ('anon','authenticated','service_role','authenticator','supabase_auth_admin')
      or m.rolname in ('anon','authenticated','service_role','authenticator','supabase_auth_admin')
    order by 1,2,3`,
  objetos: `select n.nspname,c.relname objeto,c.relkind::text tipo,pg_get_userbyid(c.relowner) dono,
    c.relacl::text acl,c.relrowsecurity rls,c.relforcerowsecurity force_rls from pg_class c
    join pg_namespace n on n.oid=c.relnamespace where n.nspname in (${schemas}) and c.relkind in ('r','p','v','m','f','S')
    union all select n.nspname,p.oid::regprocedure::text,p.prokind::text,pg_get_userbyid(p.proowner),
    p.proacl::text,false,false from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in (${schemas}) order by 1,2,3`,
  politicas: `select schemaname,tablename,policyname,cmd,roles::text[] roles,qual,with_check,permissive
    from pg_policies where schemaname in (${schemas}) order by 1,2,3`,
  dependencias: `select n.nspname,p.oid::regprocedure::text rotina,d.deptype,
    pg_describe_object(d.refclassid,d.refobjid,d.refobjsubid) dependencia
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace join pg_depend d
    on d.classid='pg_proc'::regclass and d.objid=p.oid
    where n.nspname in (${schemas}) order by 1,2,3,4`
}
export async function inventariarPreflight(client) {
  const inventario = {}
  for (const [nome,sql] of Object.entries(consultas)) inventario[nome]=(await client.query(sql)).rows
  const {rows:[presenca]} = await client.query(`select to_regclass('supabase_migrations.schema_migrations') is not null migrations,
    to_regclass('cron.job') is not null cron, to_regclass('magika_private.titulares_operacionais') is not null titulares,
    to_regclass('public.operacoes_criacao_grupo_whatsapp') is not null criacoes`)
  inventario.migrations=presenca.migrations?(await client.query('select version,name from supabase_migrations.schema_migrations order by version')).rows:null
  inventario.cron=presenca.cron?(await client.query(`select jobid,schedule,active,database,username,md5(command) comando_md5
    from cron.job order by jobid`)).rows:null
  const historico=presenca.criacoes?(await client.query(readFileSync(new URL('./preflight-historico-criacao.sql',import.meta.url),'utf8'))).rows:[]
  const semTitular=presenca.criacoes?(await client.query(`select o.id operacao_id,o.turma_id,o.status
    from public.operacoes_criacao_grupo_whatsapp o where (to_jsonb(o)->>'execucao_integracao_id') is null
    and o.status in ('processando','grupo_criado','indeterminada')
    ${presenca.titulares?"and not exists (select 1 from magika_private.titulares_operacionais t where t.fila='criacao' and t.operacao_id=o.id)":''}
    order by o.turma_id,o.id`)).rows:[]
  return {inventario,historico,semTitular}
}
export function resumirInventario(inventario) {
  return Object.fromEntries(Object.entries(inventario).map(([nome,linhas])=>[
    nome,{sha256:digest(linhas),quantidade:linhas?.length??null}
  ]))
}
export function avaliarPreflight({inventario,historico,semTitular}, referencia) {
  assert.ok(referencia?.migrations && Array.isArray(referencia.candidatas), 'Referência revisada e sequência candidata são obrigatórias')
  const evidencias=resumirInventario(inventario)
  const divergencias=Object.entries(evidencias).filter(([nome,v])=>v.sha256!==referencia.hashes?.[nome])
    .map(([componente])=>({componente,tipo:'inventario_divergente'}))
  const aplicadas=new Set((inventario.migrations??[]).map(m=>m.version))
  if (!inventario.migrations || digest(inventario.migrations)!==digest(referencia.migrations)) divergencias.push({componente:'migrations',tipo:'historico_divergente'})
  const sobrepostas=referencia.candidatas.filter(v=>aplicadas.has(v))
  if(sobrepostas.length) divergencias.push({componente:'migrations',tipo:'candidata_ja_aplicada',versoes:sobrepostas})
  if(historico.length)divergencias.push({componente:'criacao',tipo:'historico_ambiguo',registros:historico})
  if(semTitular.length)divergencias.push({componente:'criacao',tipo:'titularidade_ausente',registros:semTitular})
  return {autorizado:false,resultado:divergencias.length?'BLOQUEADO':'COMPATIVEL_COM_REFERENCIA',evidencias,divergencias}
}
