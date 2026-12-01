-- Executar em banco descartável após instalar propostas.
-- psql -v ON_ERROR_STOP=1 -v usuario_fixture=<uuid> -f arquivo
begin;
select set_config('request.jwt.claims',json_build_object('sub',:'usuario_fixture','role','authenticated')::text,true);
set local role authenticated;
do $$
declare p jsonb; i jsonb;
begin
 p:=public.crm_pagamentos_pagina(1,0);
 if jsonb_typeof(p->'itens') is distinct from 'array' or jsonb_array_length(p->'itens')>1 then raise exception 'Página inválida'; end if;
 i:=public.crm_indicadores_comerciais(50000);
 if (i->>'meta_brl')::numeric is distinct from 50000::numeric or (i->>'quantidade')::bigint is null then raise exception 'Indicadores inválidos'; end if;
 begin
  perform public.crm_pagamentos_pagina(201,0);
  raise exception 'Limite inválido aceito';
 exception when invalid_parameter_value then null;
 end;
 begin
  perform public.crm_indicadores_comerciais(0);
  raise exception 'Meta inválida aceita';
 exception when invalid_parameter_value then null;
 end;
end $$;
rollback;
