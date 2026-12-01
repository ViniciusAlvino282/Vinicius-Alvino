-- Regressão local após instalar as duas propostas; sem alterações persistentes.
begin;
set local role authenticated;
select set_config('request.jwt.claims','{}',true);
do $$
begin
 begin
  perform public.crm_pagamentos_pagina(50,0);
  raise exception 'RPC pagamentos aceitou sessão sem identidade';
 exception when insufficient_privilege then null;
 end;
 begin
  perform public.crm_indicadores_comerciais(50000);
  raise exception 'RPC indicadores aceitou sessão sem identidade';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role;
do $$
begin
 if has_function_privilege('anon','public.crm_pagamentos_pagina(integer,integer)','EXECUTE') or
 has_function_privilege('anon','public.crm_indicadores_comerciais(numeric)','EXECUTE') then
 raise exception 'Grant anon indevido';
 end if;
end $$;
rollback;
