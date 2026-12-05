import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

export function ensaiarBackupM08({container,database,docker,executar,admin}) {
 assert.match(container,/^magika-catalogo-[a-f0-9]{10}$/)
 assert.match(database,/^magika_concorrencia_[a-f0-9]{10}$/)
 assert.match(admin,/^magika_admin_laboratorio$/)
 assert.equal(executar('SELECT modo FROM magika_private.marcos_operacao;'),'legado')
 assert.equal(executar("SELECT quantidade FROM public.gerar_notificacoes_automaticas() WHERE tipo='acesso_proximo_vencimento';"),'0')
 executar(`
  INSERT INTO public.alunos(id,nome,telefone)
   VALUES('a8110000-0000-4000-8000-000000000001','Backup sintético M08','+558190012811');
  INSERT INTO public.grupos_whatsapp(id,nome,whatsapp_group_id,ativo,autorizado,disponivel_no_whatsapp,modo_operacao)
   VALUES('a8110000-0000-4000-8000-000000000002','Grupo sintético backup','120363790900008011@g.us',true,true,true,'operacao_controlada');
  INSERT INTO public.periodos_acesso(aluno_id,grupo_id,inicio_em,termina_em,status)
   VALUES('a8110000-0000-4000-8000-000000000001','a8110000-0000-4000-8000-000000000002',
    '2031-06-14 08:00-03','2031-06-20 08:00-03','ativo');
  INSERT INTO magika_private.marcos_notificacao(nome,antecedencia_max,dias,ativo)
   VALUES('Backup M08',7,ARRAY[2],true);
  SELECT magika_private.marcos_mudar_modo('marcos');
  SELECT magika_private.marcos_materializar('2031-06-18 12:00-03');`)
 assert.equal(executar('SELECT count(*) FROM magika_private.marcos_oportunidades WHERE notificacao_id IS NOT NULL;'),'1')

 const bancoRestore=database+'_backup'
 const pg=(args)=>docker(['exec',container,...args])
 const ler=(banco,input)=>docker(['exec','-i',container,'psql','-U','postgres','-XAtq','-d',banco,'-v','ON_ERROR_STOP=1','-f','-'],input)
 const snapshot=`SELECT jsonb_build_object(
  'modo',(SELECT modo FROM magika_private.marcos_operacao),
  'fila',(SELECT jsonb_agg(to_jsonb(n) ORDER BY id) FROM public.notificacoes n),
  'marcos',(SELECT jsonb_agg(to_jsonb(m) ORDER BY id) FROM magika_private.marcos_notificacao m),
  'oportunidades',(SELECT jsonb_agg(to_jsonb(o) ORDER BY aluno_id,grupo_id,dia) FROM magika_private.marcos_oportunidades o),
  'historico',(SELECT jsonb_agg(to_jsonb(h) ORDER BY id) FROM magika_private.marcos_oportunidades_historico h),
  'horarios',(SELECT jsonb_agg(to_jsonb(h)) FROM magika_private.marcos_notificacao_horarios h),
  'seguranca',(SELECT jsonb_agg(jsonb_build_array(c.relname,pg_get_userbyid(relowner),coalesce(relacl,acldefault(CASE WHEN relkind='S' THEN 's'::"char" ELSE 'r'::"char" END,relowner))::text,relrowsecurity) ORDER BY relname)
   FROM pg_class c WHERE relname LIKE 'marcos%' AND relnamespace='magika_private'::regnamespace AND relkind IN ('r','S')),
  'rpc',(SELECT jsonb_agg(jsonb_build_array(pronamespace::regnamespace::text,proname,pg_get_function_identity_arguments(oid),pg_get_userbyid(proowner),coalesce(proacl,acldefault('f',proowner))::text,prosecdef) ORDER BY pronamespace::regnamespace::text,proname,pg_get_function_identity_arguments(oid))
   FROM pg_proc WHERE proname LIKE 'crm%marco%' OR proname IN ('gerar_notificacoes_automaticas','iniciar_envio_notificacao'))
 );`
 const antes=ler(database,snapshot)
 pg(['pg_dump','-U','postgres','--format=custom','--file=/tmp/m08.dump',database])
 pg(['pg_dumpall','-U','postgres','--roles-only','--no-role-passwords','--file=/tmp/m08-roles.sql'])
 const manifesto=pg(['pg_restore','--list','/tmp/m08.dump'])
 assert.match(manifesto,/TABLE DATA.*marcos_oportunidades_historico/)
 assert.match(manifesto,/ACL.*marcos_gerar_proximidade/)
 assert.match(pg(['sha256sum','/tmp/m08.dump','/tmp/m08-roles.sql']),/^[a-f0-9]{64}/)
 pg(['createdb','-U','postgres',bancoRestore])
 pg(['pg_restore','-U','postgres','--exit-on-error','--single-transaction','--dbname='+bancoRestore,'/tmp/m08.dump'])
 assert.deepEqual(JSON.parse(ler(bancoRestore,snapshot)),JSON.parse(antes))
 ler(bancoRestore,readFileSync(new URL('../admin/etapa15/reverter-operacao-marcos-m08.sql',import.meta.url),'utf8'))
 const recuperado=JSON.parse(ler(bancoRestore,snapshot))
 assert.equal(recuperado.modo,'pausado')
 assert.deepEqual({...recuperado,modo:'marcos'},JSON.parse(antes))
 console.log('OK M08: backup lógico, restore com owners/ACL/RLS, histórico e pausa sem perda')
}
