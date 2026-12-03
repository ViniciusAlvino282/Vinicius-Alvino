-- Candidato adicional pos-H1. Artefato de producao permanece bloqueado pelo gerador.
BEGIN;
DO $$ BEGIN IF (current_database() !~ '^magika_concorrencia_[a-f0-9]{10}$' AND (
  current_database() !~ '^magika_adaptador_[a-f0-9]{8}$' OR EXISTS (SELECT 1 FROM pg_constraint WHERE conname='integracao_bloqueada')))
  OR session_user <> 'postgres' OR current_user <> 'postgres'
THEN RAISE EXCEPTION 'Somente laboratorio'; END IF; END $$;

CREATE FUNCTION magika_private.motivo_obsolescencia_notificacao(n public.notificacoes)
RETURNS text LANGUAGE plpgsql SET search_path='' AS $$
DECLARE periodo public.periodos_acesso%ROWTYPE;
BEGIN
  IF n.execucao_integracao_id IS NOT NULL OR n.canal<>'whatsapp'
    OR n.tipo NOT IN ('acesso_proximo_vencimento','acesso_vencido') THEN RETURN NULL; END IF;
  SELECT p.* INTO periodo FROM public.periodos_acesso p
  WHERE p.id=n.periodo_acesso_id AND p.aluno_id=n.aluno_id AND p.grupo_id=n.grupo_id
    AND p.execucao_integracao_id IS NULL;
  IF NOT FOUND THEN RETURN 'periodo_sem_evidencia'; END IF;
  IF n.tipo='acesso_proximo_vencimento' THEN
    IF periodo.status<>'ativo' OR periodo.termina_em<=clock_timestamp() THEN RETURN 'aviso_fora_da_vigencia'; END IF;
    RETURN NULL;
  END IF;
  IF periodo.status<>'vencido' OR periodo.termina_em>clock_timestamp() THEN RETURN 'vencimento_nao_confirmado'; END IF;
  IF EXISTS (SELECT 1 FROM public.periodos_acesso p WHERE p.aluno_id=n.aluno_id
    AND p.grupo_id=n.grupo_id AND p.execucao_integracao_id IS NULL
    AND p.status IN ('ativo','agendado') AND p.termina_em>clock_timestamp())
  THEN RETURN 'acesso_protegido'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.operacoes_grupo_whatsapp o JOIN public.pagamentos p ON p.id=o.pagamento_id
    WHERE o.aluno_id=n.aluno_id AND o.grupo_id=n.grupo_id AND o.execucao_integracao_id IS NULL
      AND p.execucao_integracao_id IS NULL AND p.status='aprovado'
      AND o.acao='adicionar' AND o.tipo_concessao='renovacao'
      AND o.status IN ('pendente','processando','falha','indeterminada')
  ) THEN RETURN 'renovacao_em_tratamento'; END IF;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION magika_private.motivo_obsolescencia_notificacao(public.notificacoes) FROM PUBLIC,anon,authenticated,service_role,magika_integracao;

CREATE FUNCTION magika_private.cancelar_notificacao_obsoleta(n public.notificacoes, motivo text, fase text)
RETURNS void LANGUAGE sql SET search_path='' AS $$
  UPDATE public.notificacoes q SET status='cancelada',worker_id=NULL,lease_token=NULL,lease_expires_at=NULL,
    updated_at=clock_timestamp(),dados=(CASE jsonb_typeof(q.dados) WHEN 'object' THEN q.dados
      ELSE jsonb_build_object('dados_originais',q.dados) END)
      || jsonb_build_object('obsolescencia_pos_h1',jsonb_build_object('motivo',motivo,
        'fase',fase,'em',clock_timestamp(),'status_anterior',q.status,'worker_id',q.worker_id))
  WHERE q.id=n.id AND q.status=n.status AND q.envio_iniciado_em IS NULL
    AND q.lease_token IS NOT DISTINCT FROM n.lease_token AND q.execucao_integracao_id IS NULL;
$$;
REVOKE ALL ON FUNCTION magika_private.cancelar_notificacao_obsoleta(public.notificacoes,text,text) FROM PUBLIC,anon,authenticated,service_role,magika_integracao;

CREATE OR REPLACE FUNCTION integracao_privada.reivindicar_notificacoes(p_limite integer, p_worker_id uuid, p_lease_segundos integer, p_execucao_id uuid, p_identidade uuid)
 RETURNS TABLE(notificacao_id uuid, aluno_id uuid, aluno_nome text, telefone text, grupo_id uuid, grupo_nome text, tipo text, mensagem text, tentativas integer, worker_id uuid, lease_token uuid, lease_expires_at timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare aviso public.notificacoes%ROWTYPE; motivo text;
begin
  if p_limite is null or p_limite < 1 or p_limite > 100 then
    raise exception 'O limite deve ser de 1 a 100.';
  end if;
  if p_worker_id is null then raise exception 'p_worker_id e obrigatorio.'; end if;
  if p_lease_segundos is null or p_lease_segundos < 60 or p_lease_segundos > 3600 then
    raise exception 'Lease deve ser de 60 a 3600 segundos.';
  end if;

  update public.notificacoes n
     set status = case when n.envio_iniciado_em is null then 'falha' else 'resultado_indeterminado' end,
         ultimo_erro = case
           when n.envio_iniciado_em is null then 'Lease expirado antes do inicio do envio; liberada para nova tentativa.'
           else 'Lease expirado apos inicio do envio; verificar no WhatsApp antes de reenviar.'
         end,
         agendada_para = case when n.envio_iniciado_em is null
           then pg_catalog.now() + interval '60 seconds' else n.agendada_para end,
         worker_id = null, lease_token = null, lease_expires_at = null,
         updated_at = pg_catalog.now()
   where n.execucao_integracao_id is not distinct from p_execucao_id and n.status = 'processando'
     and ((n.lease_expires_at is not null and n.lease_expires_at <= pg_catalog.now())
       or (n.lease_expires_at is null and n.updated_at < pg_catalog.now() - interval '15 minutes'));

  IF p_execucao_id IS NULL THEN
    FOR aviso IN SELECT n.* FROM public.notificacoes n
      WHERE n.execucao_integracao_id IS NULL AND n.status IN ('pendente','falha')
        AND n.envio_iniciado_em IS NULL AND n.canal='whatsapp' AND n.agendada_para<=clock_timestamp()
        AND magika_private.motivo_obsolescencia_notificacao(n) IS NOT NULL
      ORDER BY n.agendada_para,n.id LIMIT p_limite FOR UPDATE SKIP LOCKED
    LOOP
      motivo:=magika_private.motivo_obsolescencia_notificacao(aviso);
      IF motivo IS NOT NULL THEN PERFORM magika_private.cancelar_notificacao_obsoleta(aviso,motivo,'reivindicacao'); END IF;
    END LOOP;
  END IF;

  return query
  with selecionadas as (
    select n.id
    from public.notificacoes n
    where n.execucao_integracao_id is not distinct from p_execucao_id and n.status in ('pendente','falha')
      and n.canal = 'whatsapp'
      and n.tipo in ('acesso_proximo_vencimento','acesso_vencido','renovacao_confirmada','mensagem_manual')
      and n.agendada_para <= pg_catalog.now()
      and n.tentativas < 5
      and (p_execucao_id is not null or (n.envio_iniciado_em is null and magika_private.motivo_obsolescencia_notificacao(n) is null))
    order by n.agendada_para,n.created_at
    for update skip locked
    limit p_limite
  ),
  atualizadas as (
    update public.notificacoes n
       set status='processando', tentativas=n.tentativas+1, ultimo_erro=null,
           worker_id=p_worker_id, lease_token=gen_random_uuid(),
           executor_integracao_lease_id=p_identidade, credencial_envio_integracao_sha256=null, retorno_integracao_em=null,
           lease_expires_at=pg_catalog.now() + (p_lease_segundos * interval '1 second'),
           envio_iniciado_em=null, updated_at=pg_catalog.now()
      from selecionadas s where n.id=s.id and n.execucao_integracao_id is not distinct from p_execucao_id
    returning n.id,n.aluno_id,n.grupo_id,n.tipo,n.mensagem,n.tentativas,
              n.worker_id,n.lease_token,n.lease_expires_at
  )
  select u.id,u.aluno_id,a.nome,a.telefone,u.grupo_id,g.nome,u.tipo,u.mensagem,
         u.tentativas,u.worker_id,u.lease_token,u.lease_expires_at
  from atualizadas u
  join public.alunos a on a.id=u.aluno_id
  left join public.grupos_whatsapp g on g.id=u.grupo_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.iniciar_envio_notificacao(p_notificacao_id uuid,p_worker_id uuid,p_lease_token uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $function$
DECLARE aviso public.notificacoes%ROWTYPE; motivo text;
BEGIN
  PERFORM magika_private.limite_worker_vinculado(p_worker_id,'notificacao');
  SELECT n.* INTO aviso FROM public.notificacoes n WHERE n.id=p_notificacao_id
    AND n.execucao_integracao_id IS NULL AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token
    AND n.status='processando' AND n.envio_iniciado_em IS NULL AND n.lease_expires_at>clock_timestamp();
  IF NOT FOUND THEN RETURN false; END IF;
  IF aviso.tipo IN ('acesso_proximo_vencimento','acesso_vencido') AND aviso.grupo_id IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(aviso.aluno_id::text || ':' || aviso.grupo_id::text,0));
  END IF;
  SELECT n.* INTO aviso FROM public.notificacoes n WHERE n.id=p_notificacao_id
    AND n.execucao_integracao_id IS NULL AND n.worker_id=p_worker_id AND n.lease_token=p_lease_token
    AND n.status='processando' AND n.envio_iniciado_em IS NULL AND n.lease_expires_at>clock_timestamp() FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  motivo:=magika_private.motivo_obsolescencia_notificacao(aviso);
  IF motivo IS NOT NULL THEN
    PERFORM magika_private.cancelar_notificacao_obsoleta(aviso,motivo,'inicio');
    RETURN false;
  END IF;
  UPDATE public.notificacoes SET envio_iniciado_em=clock_timestamp(),
    lease_expires_at=clock_timestamp()+interval '10 minutes',updated_at=clock_timestamp()
  WHERE id=aviso.id AND lease_expires_at>clock_timestamp();
  RETURN FOUND;
END $function$;

COMMIT;
