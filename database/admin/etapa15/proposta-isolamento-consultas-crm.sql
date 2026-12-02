-- Proposta exclusiva para homologacao, apos migrations de escopo. Nao aplicar remotamente.
BEGIN;
SET LOCAL search_path = public, pg_catalog;
CREATE VIEW magika_private.crm_vw_acessos_proximos_vencimento AS SELECT pa.id AS periodo_acesso_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    pa.inicio_em,
    pa.termina_em,
    pa.termina_em::date - CURRENT_DATE AS dias_para_vencer
   FROM periodos_acesso pa
     JOIN alunos a ON a.id = pa.aluno_id
     JOIN grupos_whatsapp g ON g.id = pa.grupo_id
  WHERE pa.execucao_integracao_id IS NULL AND (pa.status = 'ativo'::text AND pa.termina_em > now() AND pa.termina_em <= (now() + '7 days'::interval));
REVOKE ALL ON magika_private.crm_vw_acessos_proximos_vencimento FROM PUBLIC, anon, authenticated, service_role;
CREATE VIEW magika_private.crm_vw_acessos_vencidos AS SELECT pa.id AS periodo_acesso_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    pa.termina_em,
    pa.status AS status_periodo,
    part.status AS status_participacao
   FROM periodos_acesso pa
     JOIN alunos a ON a.id = pa.aluno_id
     JOIN grupos_whatsapp g ON g.id = pa.grupo_id
     LEFT JOIN participacoes_grupo part ON part.aluno_id = pa.aluno_id AND part.grupo_id = pa.grupo_id
  WHERE pa.execucao_integracao_id IS NULL AND (pa.status = 'vencido'::text OR pa.status = 'ativo'::text AND pa.termina_em <= now());
REVOKE ALL ON magika_private.crm_vw_acessos_vencidos FROM PUBLIC, anon, authenticated, service_role;
CREATE VIEW magika_private.crm_vw_matriculas_solicitadas AS SELECT m.id AS matricula_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    c.nome AS curso,
    t.nome AS turma,
    m.data_matricula,
    m.status AS status_matricula,
    ultimo_pagamento.status AS status_ultimo_pagamento,
    ultimo_pagamento.provedor,
    ultimo_pagamento.valor AS valor_ultimo_pagamento
   FROM matriculas m
     JOIN alunos a ON a.id = m.aluno_id
     JOIN cursos c ON c.id = m.curso_id
     LEFT JOIN turmas t ON t.id = m.turma_id
     LEFT JOIN LATERAL ( SELECT pg.status,
            pg.provedor,
            pg.valor
           FROM pagamentos pg
          WHERE pg.matricula_id = m.id
          ORDER BY pg.created_at DESC
         LIMIT 1) ultimo_pagamento ON true
  WHERE m.execucao_integracao_id IS NULL AND (m.status = 'solicitada'::text);
REVOKE ALL ON magika_private.crm_vw_matriculas_solicitadas FROM PUBLIC, anon, authenticated, service_role;
CREATE VIEW magika_private.crm_vw_notificacoes_pendentes AS SELECT n.id,
    n.aluno_id,
    a.nome AS aluno,
    a.telefone,
    n.grupo_id,
    g.nome AS grupo,
    n.periodo_acesso_id,
    n.tipo,
    n.canal,
    n.status,
    n.mensagem,
    n.agendada_para,
    n.tentativas,
    n.ultimo_erro,
    n.created_at
   FROM notificacoes n
     JOIN alunos a ON a.id = n.aluno_id
     LEFT JOIN grupos_whatsapp g ON g.id = n.grupo_id
  WHERE n.execucao_integracao_id IS NULL AND ((n.status = ANY (ARRAY['pendente'::text, 'falha'::text])) AND n.agendada_para <= now());
REVOKE ALL ON magika_private.crm_vw_notificacoes_pendentes FROM PUBLIC, anon, authenticated, service_role;
CREATE VIEW magika_private.crm_vw_pagamentos_pendentes AS SELECT pg.id AS pagamento_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    p.nome AS produto,
    pg.valor,
    pg.moeda,
    pg.provedor,
    pg.referencia_externa,
    pg.created_at AS registrado_em
   FROM pagamentos pg
     JOIN alunos a ON a.id = pg.aluno_id
     LEFT JOIN produtos p ON p.id = pg.produto_id
  WHERE pg.execucao_integracao_id IS NULL AND (pg.status = 'pendente'::text);
REVOKE ALL ON magika_private.crm_vw_pagamentos_pendentes FROM PUBLIC, anon, authenticated, service_role;
CREATE VIEW magika_private.crm_vw_remocoes_pendentes AS SELECT part.id AS participacao_id,
    a.id AS aluno_id,
    a.nome AS aluno,
    a.telefone,
    g.id AS grupo_id,
    g.nome AS grupo,
    part.entrou_em,
    part.status AS status_participacao
   FROM participacoes_grupo part
     JOIN alunos a ON a.id = part.aluno_id
     JOIN grupos_whatsapp g ON g.id = part.grupo_id
  WHERE part.execucao_integracao_id IS NULL AND (part.status = 'remocao_pendente'::text);
REVOKE ALL ON magika_private.crm_vw_remocoes_pendentes FROM PUBLIC, anon, authenticated, service_role;
CREATE OR REPLACE FUNCTION magika_private.crm_dashboard_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_perfil text;
  v_resultado jsonb;
begin
  if auth.uid() is null then
    raise exception 'Acesso negado' using errcode='42501';
  end if;
  v_perfil := magika_private.perfil();
  if coalesce(v_perfil, '') not in ('administrador', 'operador') then
    raise exception 'Acesso negado' using errcode='42501';
  end if;

  select jsonb_build_object(
    'perfil', v_perfil,
    'dashboard', jsonb_build_array(jsonb_build_object(
      'alunos',(select count(*) from public.alunos where execucao_integracao_id is null),
      'cursos',(select count(*) from public.cursos where ativo=true and execucao_integracao_id is null),
      'turmas',(select count(*) from public.turmas where execucao_integracao_id is null),
      'matriculas',(select count(*) from public.matriculas where execucao_integracao_id is null),
      'pagamentos_pendentes',(select count(*) from magika_private.crm_vw_pagamentos_pendentes),
      'matriculas_solicitadas',(select count(*) from magika_private.crm_vw_matriculas_solicitadas),
      'acessos_proximos_vencimento',(select count(*) from magika_private.crm_vw_acessos_proximos_vencimento),
      'acessos_vencidos',(select count(*) from magika_private.crm_vw_acessos_vencidos),
      'remocoes_pendentes',(select count(*) from magika_private.crm_vw_remocoes_pendentes),
      'notificacoes_pendentes',(select count(*) from magika_private.crm_vw_notificacoes_pendentes)
    )),
    'courses',(
      select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
      from (
        select c.id,c.nome,c.descricao,c.formato,c.ativo,count(distinct t.id)::int as quantidade_turmas
        from public.cursos c
        left join public.turmas t on t.curso_id=c.id
        where c.execucao_integracao_id is null
        group by c.id,c.nome,c.descricao,c.formato,c.ativo
        order by c.nome limit 200
      ) x
    ),
    'students',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
        select a.id,a.nome,a.email,a.telefone,c.nome as curso,t.nome as turma,
          coalesce(pa.status,m.status,'sem_status') as status,pa.termina_em
        from public.alunos a
        left join lateral (
          select m.* from public.matriculas m
          where m.aluno_id=a.id and m.execucao_integracao_id is null order by m.created_at desc limit 1
        ) m on true
        left join public.cursos c on c.id=m.curso_id
        left join public.turmas t on t.id=m.turma_id
        left join lateral (
          select p.* from public.periodos_acesso p
          where p.aluno_id=a.id and p.execucao_integracao_id is null order by p.termina_em desc nulls last limit 1
        ) pa on true
        where a.execucao_integracao_id is null
        order by a.nome limit 200
      ) x
    ) else '[]'::jsonb end,
    'access',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select periodo_acesso_id,aluno_id,aluno,telefone,grupo_id,grupo,termina_em,status_periodo,status_participacao
            from magika_private.crm_vw_acessos_vencidos order by termina_em limit 200) x
    ) else '[]'::jsonb end,
    'accessUpcoming',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select periodo_acesso_id,aluno_id,aluno,telefone,grupo_id,grupo,inicio_em,termina_em,dias_para_vencer
            from magika_private.crm_vw_acessos_proximos_vencimento order by termina_em limit 200) x
    ) else '[]'::jsonb end,
    'payments',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (
        select p.id as pagamento_id,p.aluno_id,a.nome as aluno,
               p.produto_id,coalesce(pr.nome,'Produto não vinculado') as produto,
               p.matricula_id,p.valor,p.moeda,p.status,p.provedor,
               p.referencia_externa,p.comprado_em,p.pago_em,p.created_at as registrado_em
        from public.pagamentos p
        join public.alunos a on a.id=p.aluno_id
        left join public.produtos pr on pr.id=p.produto_id
        where p.execucao_integracao_id is null
        order by p.comprado_em desc,p.created_at desc,p.id
      ) x
    ) else '[]'::jsonb end,
    'groups',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select g.id,g.nome,g.ativo,g.autorizado,g.disponivel_no_whatsapp,g.modo_operacao,t.nome as turma
            from public.grupos_whatsapp g left join public.turmas t on t.id=g.turma_id
            where g.execucao_integracao_id is null
            order by g.nome limit 200) x
    ) else '[]'::jsonb end,
    'notifications',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select id,aluno_id,aluno,grupo_id,grupo,periodo_acesso_id,tipo,canal,status,agendada_para,tentativas
            from magika_private.crm_vw_notificacoes_pendentes order by agendada_para limit 200) x
    ) else '[]'::jsonb end,
    'operations',case when v_perfil in ('administrador','operador') then (
      select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb)
      from (select participacao_id,aluno_id,aluno,telefone,grupo_id,grupo,entrou_em,status_participacao
            from magika_private.crm_vw_remocoes_pendentes order by entrou_em limit 200) x
    ) else '[]'::jsonb end
  ) into v_resultado;
  if v_perfil in ('administrador','operador')
     and pg_catalog.to_regprocedure('magika_private.crm_listar_tentativas_esgotadas(integer)') is not null then
    v_resultado := pg_catalog.jsonb_set(v_resultado,'{central_operacoes}',magika_private.crm_listar_tentativas_esgotadas(100));
  end if;
  return v_resultado;
end
$function$;
CREATE OR REPLACE FUNCTION public.crm_curso_conteudo_mvp(p_curso_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
 if (select auth.uid()) is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador')
 then raise exception 'Acesso negado' using errcode='42501'; end if;
 if not exists(select 1 from public.cursos where id=p_curso_id and execucao_integracao_id is null) then raise exception 'Curso nao encontrado';end if;
 select jsonb_build_object(
   'curso_id',p_curso_id,
   'modulos',coalesce((
     select jsonb_agg(jsonb_build_object('id',m.id,'titulo',m.titulo,'descricao',m.descricao,'ordem',m.ordem,
       'aulas',coalesce((
         select jsonb_agg(jsonb_build_object('id',a.id,'titulo',a.titulo,'descricao',a.descricao,'tipo',a.tipo,
           'ordem',a.ordem,'duracao_estimada_minutos',a.duracao_estimada_minutos)
           order by a.ordem,a.created_at)
         from public.curso_aulas a where a.execucao_integracao_id is null and a.modulo_id=m.id and a.ativo
       ),'[]'::jsonb)
     ) order by m.ordem,m.created_at)
     from public.curso_modulos m where m.execucao_integracao_id is null and m.curso_id=p_curso_id and m.ativo
   ),'[]'::jsonb),
   'midias',coalesce((
     select jsonb_agg(jsonb_build_object('id',im.id,'tipo',im.tipo,'storage_path',im.storage_path,
       'url_externa',im.url_externa,'texto_alternativo',im.texto_alternativo,'ordem',im.ordem)
       order by im.ordem,im.created_at)
     from public.curso_midias im where im.execucao_integracao_id is null and im.curso_id=p_curso_id
   ),'[]'::jsonb),
   'turmas',coalesce((
     select jsonb_agg(jsonb_build_object('id',t.id,'nome',t.nome,'data_inicio',t.data_inicio,
       'data_fim',t.data_fim,'fuso_horario',t.fuso_horario,'status',t.status,
       'encontros',coalesce((
         select jsonb_agg(jsonb_build_object('id',en.id,'titulo',en.titulo,'inicio_em',en.inicio_em,
           'fim_em',en.fim_em,'plataforma',en.plataforma,'url_transmissao',en.url_transmissao,
           'status',en.status) order by en.inicio_em)
         from public.turma_encontros en where en.execucao_integracao_id is null and en.turma_id=t.id
       ),'[]'::jsonb)
     ) order by t.data_inicio,t.nome)
     from public.turmas t where t.execucao_integracao_id is null and t.curso_id=p_curso_id
   ),'[]'::jsonb),
   'materiais',coalesce((
     select jsonb_agg(jsonb_build_object('id',mt.id,'titulo',mt.titulo,'tipo',mt.tipo,'aula_id',mt.aula_id,
       'url_externa',mt.url_externa,'visibilidade',mt.visibilidade,'status_publicacao',mt.status_publicacao)
       order by mt.ordem,mt.created_at)
     from public.curso_materiais mt where mt.execucao_integracao_id is null and mt.curso_id=p_curso_id
   ),'[]'::jsonb)
 ) into v_result;
 return v_result;
end $function$;
CREATE OR REPLACE FUNCTION public.crm_curso_item_atualizar_mvp(p_tipo text, p_dados jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_id uuid;
 v_curso uuid;
 v_titulo text;
 v_duracao integer;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador')
 then raise exception 'Acesso negado' using errcode='42501'; end if;
 if p_dados is null or jsonb_typeof(p_dados)<>'object'
 then raise exception 'Dados de edição inválidos';end if;
 v_id:=nullif(p_dados->>'id','')::uuid;
 v_curso:=nullif(p_dados->>'curso_id','')::uuid;
 v_titulo:=nullif(btrim(p_dados->>'titulo'),'');
 if v_id is null or v_curso is null or v_titulo is null or length(v_titulo)>220
 then raise exception 'Id, curso e título válido são obrigatórios';end if;
 if p_tipo='modulo' then
  update public.curso_modulos m set
    titulo=v_titulo,
    updated_at=now()
  from public.cursos c
  where m.id=v_id and m.execucao_integracao_id is null and c.execucao_integracao_id is null and m.curso_id=v_curso and c.id=m.curso_id
    and m.ativo and c.status_publicacao<>'arquivado'
  returning m.id into v_id;
 elsif p_tipo='aula' then
  v_duracao:=nullif(p_dados->>'duracao_estimada_minutos','')::integer;
  if v_duracao is not null and v_duracao<=0 then
   raise exception 'Duração deve ser maior que zero';end if;
  update public.curso_aulas a set
    titulo=v_titulo,
    duracao_estimada_minutos=v_duracao,
    updated_at=now()
  from public.curso_modulos m, public.cursos c
  where a.id=v_id and a.execucao_integracao_id is null and m.execucao_integracao_id is null and c.execucao_integracao_id is null and a.modulo_id=m.id
    and m.curso_id=v_curso and c.id=m.curso_id
    and a.ativo and m.ativo and c.status_publicacao<>'arquivado'
  returning a.id into v_id;
 else
  raise exception 'Tipo de edição não permitido';end if;
 if not found then raise exception 'Conteúdo não encontrado ou arquivado';end if;
 return v_id;
end $function$;
CREATE OR REPLACE FUNCTION public.crm_curso_item_salvar_mvp(p_tipo text, p_dados jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid;v_curso uuid;v_modulo uuid;v_aula uuid;v_turma uuid;v_fuso text;v_tipo text;v_titulo text;v_url text;v_ordem integer;
begin
 if (select auth.uid()) is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador')
 then raise exception 'Acesso negado' using errcode='42501';end if;
 if p_dados is null or jsonb_typeof(p_dados)<>'object' then raise exception 'Dados invalidos';end if;
 v_titulo:=nullif(btrim(p_dados->>'titulo'),'');
 if v_titulo is null or length(v_titulo)>220 then raise exception 'Titulo obrigatorio (max 220)';end if;
 v_ordem:=coalesce(nullif(p_dados->>'ordem','')::int,0);
 if v_ordem<0 then raise exception 'Ordem invalida';end if;
 if p_tipo='modulo' then
   v_curso:=nullif(p_dados->>'curso_id','')::uuid;
   if not exists(select 1 from public.cursos where id=v_curso and execucao_integracao_id is null and status_publicacao<>'arquivado')
   then raise exception 'Curso inexistente ou arquivado';end if;
   insert into public.curso_modulos(curso_id,titulo,descricao,ordem)
   values(v_curso,v_titulo,p_dados->>'descricao',v_ordem) returning id into v_id;
 elsif p_tipo='aula' then
   v_modulo:=nullif(p_dados->>'modulo_id','')::uuid;
   if not exists(select 1 from public.curso_modulos m join public.cursos c on c.id=m.curso_id
     where m.id=v_modulo and m.execucao_integracao_id is null and c.execucao_integracao_id is null and m.ativo and c.status_publicacao<>'arquivado')
   then raise exception 'Modulo inexistente ou curso arquivado';end if;
   insert into public.curso_aulas(modulo_id,titulo,descricao,ordem,duracao_estimada_minutos)
   values(v_modulo,v_titulo,p_dados->>'descricao',v_ordem,
     nullif(p_dados->>'duracao_estimada_minutos','')::int) returning id into v_id;
 elsif p_tipo='material' then
   v_curso:=nullif(p_dados->>'curso_id','')::uuid;
   v_aula:=nullif(p_dados->>'aula_id','')::uuid;
   v_url:=nullif(btrim(p_dados->>'url_externa'),'');
   if v_url is null or v_url !~* '^https://[^[:space:]]+$' or length(v_url)>2000
   then raise exception 'Link HTTPS obrigatorio';end if;
   if not exists(select 1 from public.cursos where id=v_curso and execucao_integracao_id is null and status_publicacao<>'arquivado')
   then raise exception 'Curso inexistente ou arquivado';end if;
   if v_aula is not null and not exists (
     select 1 from public.curso_aulas a join public.curso_modulos m on m.id=a.modulo_id
     where a.id=v_aula and a.execucao_integracao_id is null and m.execucao_integracao_id is null and m.curso_id=v_curso
   ) then raise exception 'Aula nao pertence ao curso'; end if;
   insert into public.curso_materiais(curso_id,aula_id,titulo,tipo,url_externa,visibilidade,ordem)
   values(v_curso,v_aula,v_titulo,'link',v_url,'interno',v_ordem) returning id into v_id;
 elsif p_tipo='midia' then
   v_curso:=nullif(p_dados->>'curso_id','')::uuid;
   v_url:=nullif(btrim(p_dados->>'url_externa'),'');
   v_tipo:=nullif(p_dados->>'tipo_midia','');
   if v_tipo not in ('capa','banner','folder','galeria') then raise exception 'Tipo de imagem invalido';end if;
   if v_url is null or v_url !~* '^https://[^[:space:]]+$' or length(v_url)>2000
   then raise exception 'URL HTTPS obrigatoria';end if;
   if not exists(select 1 from public.cursos where id=v_curso and execucao_integracao_id is null and status_publicacao<>'arquivado')
   then raise exception 'Curso inexistente ou arquivado';end if;
   insert into public.curso_midias(curso_id,tipo,url_externa,texto_alternativo,ordem)
   values(v_curso,v_tipo,v_url,v_titulo,v_ordem) returning id into v_id;
 elsif p_tipo='encontro' then
   v_turma:=nullif(p_dados->>'turma_id','')::uuid;
   v_curso:=nullif(p_dados->>'curso_id','')::uuid;
   v_url:=nullif(btrim(p_dados->>'url_transmissao'),'');
   if v_url is not null and (v_url !~* '^https://[^[:space:]]+$' or length(v_url)>2000)
   then raise exception 'URL de encontro invalida';end if;
   select t.fuso_horario into v_fuso from public.turmas t join public.cursos c on c.id=t.curso_id
     where t.id=v_turma and t.execucao_integracao_id is null and c.execucao_integracao_id is null and t.curso_id=v_curso and c.status_publicacao<>'arquivado';
   if not found then raise exception 'Turma nao pertence ao curso';end if;
   if not exists(select 1 from pg_catalog.pg_timezone_names where name=v_fuso)
   then raise exception 'Fuso horario invalido';end if;
   if nullif(p_dados->>'inicio_local','') is null then raise exception 'Data e horario obrigatorios';end if;
   insert into public.turma_encontros(turma_id,titulo,inicio_em,fuso_horario,plataforma,url_transmissao)
   values(v_turma,v_titulo,((p_dados->>'inicio_local')::timestamp at time zone v_fuso),
     v_fuso,nullif(p_dados->>'plataforma',''),v_url) returning id into v_id;
 else
   raise exception 'Tipo de item nao permitido';
 end if;
 return v_id;
end $function$;
CREATE OR REPLACE FUNCTION public.crm_curso_publicacao_mvp(p_curso_id uuid, p_acao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_status text;
begin
 if (select auth.uid()) is null or coalesce(magika_private.perfil(),'') <> 'administrador'
 then raise exception 'Somente administrador' using errcode='42501'; end if;
 if p_acao not in ('publicado','pausado','arquivado','rascunho') then raise exception 'Acao invalida'; end if;
 select status_publicacao into v_status from public.cursos where id=p_curso_id and execucao_integracao_id is null for update;
 if not found then raise exception 'Curso nao encontrado'; end if;
 if v_status='arquivado' then raise exception 'Curso arquivado'; end if;
 if p_acao='publicado' and not exists (
  select 1 from public.curso_modulos m where m.curso_id=p_curso_id and m.execucao_integracao_id is null and m.ativo
 ) then raise exception 'Curso sem modulo ativo'; end if;
 update public.cursos set status_publicacao=p_acao,updated_at=now() where id=p_curso_id and execucao_integracao_id is null;
 -- Intencionalmente NAO altera produtos.ativo ou matrículas.
end $function$;
CREATE OR REPLACE FUNCTION public.crm_curso_salvar_mvp(p_dados jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id uuid; v_nome text; v_formato text; v_descricao text; v_slug text; v_horas int; v_categoria uuid;
begin
 if (select auth.uid()) is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador')
 then raise exception 'Acesso negado' using errcode='42501'; end if;
 if p_dados is null or jsonb_typeof(p_dados)<>'object' then raise exception 'Dados invalidos'; end if;
 v_nome := nullif(btrim(p_dados->>'nome'),'');
 if v_nome is null or length(v_nome)>180 then raise exception 'Nome obrigatorio (max 180)'; end if;
 v_formato := coalesce(nullif(p_dados->>'formato',''),'turma');
 if v_formato not in ('gravado','turma','hibrido') then raise exception 'Formato invalido'; end if;
 v_descricao := p_dados->>'descricao';
 v_slug := nullif(lower(btrim(p_dados->>'slug')),'');
 if v_slug is not null and v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then raise exception 'Slug invalido'; end if;
 v_horas := nullif(p_dados->>'carga_horaria_minutos','')::int;
 if v_horas is not null and v_horas<=0 then raise exception 'Carga horaria invalida'; end if;
 v_categoria := nullif(p_dados->>'categoria_id','')::uuid;
 if v_categoria is not null and not exists (select 1 from public.curso_categorias where id=v_categoria and execucao_integracao_id is null) then raise exception 'Categoria nao encontrada'; end if;
 v_id := nullif(p_dados->>'id','')::uuid;
 if v_id is null then
  insert into public.cursos(nome,descricao,formato,subtitulo,descricao_curta,slug,carga_horaria_minutos,categoria_id,status_publicacao)
  values (v_nome,v_descricao,v_formato,p_dados->>'subtitulo',p_dados->>'descricao_curta',v_slug,v_horas,v_categoria,'rascunho')
  returning id into v_id;
 else
  update public.cursos set nome=v_nome,descricao=v_descricao,formato=v_formato,
   subtitulo=p_dados->>'subtitulo',descricao_curta=p_dados->>'descricao_curta',slug=v_slug,
   carga_horaria_minutos=v_horas,categoria_id=v_categoria,updated_at=now()
  where id=v_id and execucao_integracao_id is null and status_publicacao<>'arquivado';
  if not found then raise exception 'Curso nao encontrado ou arquivado'; end if;
 end if;
 return v_id;
end $function$;
CREATE OR REPLACE FUNCTION public.crm_cursos_listar_mvp()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (select auth.uid()) is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador')
 then raise exception 'Acesso negado' using errcode='42501'; end if;
 return coalesce(
  (select jsonb_agg((to_jsonb(c) - 'execucao_integracao_id' - 'chave_escopo_integracao') order by c.nome) from public.cursos c where c.execucao_integracao_id is null),
  '[]'::jsonb
 );
end $function$;
CREATE OR REPLACE FUNCTION public.crm_dashboard_relatorios()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_perfil text;
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  v_perfil := magika_private.perfil();
  if coalesce(v_perfil,'') not in ('administrador','operador') then
    raise exception 'Acesso negado' using errcode = '42501';
  end if;
  select pg_catalog.jsonb_build_object(
    'perfil',v_perfil,
    'gerado_em',pg_catalog.now(),
    'matriculas_por_curso',(
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'curso',x.nome,'total',x.total,'ativas',x.ativas) order by x.total desc,x.nome),'[]'::jsonb)
      from (
        select c.nome,pg_catalog.count(m.id)::integer as total,
          pg_catalog.count(m.id) filter(where m.status='ativa')::integer as ativas
        from public.cursos c
        left join public.matriculas m on m.curso_id=c.id
        where c.execucao_integracao_id is null
        group by c.id,c.nome
        order by total desc,c.nome
        limit 12
      ) x
    ),
    'matriculas_mensais',(
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'mes',pg_catalog.to_char(periodo.mes,'YYYY-MM'),
        'total',coalesce(qtd.total,0)) order by periodo.mes),'[]'::jsonb)
      from pg_catalog.generate_series(
        pg_catalog.date_trunc('month',pg_catalog.now() at time zone 'America/Sao_Paulo') - interval '5 months',
        pg_catalog.date_trunc('month',pg_catalog.now() at time zone 'America/Sao_Paulo'),
        interval '1 month'
      ) periodo(mes)
      left join (
        select pg_catalog.date_trunc('month',coalesce(m.data_matricula::timestamp,m.created_at at time zone 'America/Sao_Paulo')) mes,
               pg_catalog.count(*)::integer total
        from public.matriculas m where m.execucao_integracao_id is null
        group by 1
      ) qtd on qtd.mes=periodo.mes
    ),
    'pagamentos_mensais',(
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'mes',pg_catalog.to_char(periodo.mes,'YYYY-MM'),
        'valor_brl',coalesce(qtd.valor_brl,0),
        'quantidade',coalesce(qtd.quantidade,0)) order by periodo.mes),'[]'::jsonb)
      from pg_catalog.generate_series(
        pg_catalog.date_trunc('month',pg_catalog.now() at time zone 'America/Sao_Paulo') - interval '5 months',
        pg_catalog.date_trunc('month',pg_catalog.now() at time zone 'America/Sao_Paulo'),
        interval '1 month'
      ) periodo(mes)
      left join (
        select pg_catalog.date_trunc('month',coalesce(p.pago_em,p.comprado_em,p.created_at) at time zone 'America/Sao_Paulo') mes,
          pg_catalog.sum(p.valor) as valor_brl,pg_catalog.count(*)::integer quantidade
        from public.pagamentos p
        where p.execucao_integracao_id is null and p.status='aprovado' and p.moeda='BRL'
        group by 1
      ) qtd on qtd.mes=periodo.mes
    ),
    'acessos_a_vencer',(
      select pg_catalog.jsonb_build_object(
        'ate_7_dias',pg_catalog.count(*) filter (where p.termina_em<=pg_catalog.now()+interval '7 days'),
        'ate_15_dias',pg_catalog.count(*) filter (where p.termina_em<=pg_catalog.now()+interval '15 days'),
        'ate_30_dias',pg_catalog.count(*) filter (where p.termina_em<=pg_catalog.now()+interval '30 days'))
      from public.periodos_acesso p
      where p.execucao_integracao_id is null and p.status='ativo' and p.termina_em>pg_catalog.now()
    ),
    'operacoes_whatsapp',(
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'status',x.status,'total',x.total) order by x.status),'[]'::jsonb)
      from (select coalesce(o.status,'nao_informado') status,pg_catalog.count(*)::integer total
        from public.operacoes_grupo_whatsapp o where o.execucao_integracao_id is null group by 1) x
    ),
    'notificacoes',(
      select coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'status',x.status,'total',x.total) order by x.status),'[]'::jsonb)
      from (select coalesce(n.status,'nao_informado') status,pg_catalog.count(*)::integer total
        from public.notificacoes n where n.execucao_integracao_id is null group by 1) x
    )
  ) into v_result;
  return v_result;
end;
$function$;
COMMIT;
