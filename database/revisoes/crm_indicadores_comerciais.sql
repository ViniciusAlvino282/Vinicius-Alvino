-- Proposta local de indicadores comerciais; não altera RPC existente.
begin;
create or replace function public.crm_indicadores_comerciais(p_meta numeric default 50000)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare r jsonb; inicio timestamptz; fim timestamptz;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_meta is null or p_meta <= 0 or p_meta > 1000000000 then
  raise exception 'Meta inválida' using errcode='22023';
 end if;
 inicio := date_trunc('month',now() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo';
 fim := (date_trunc('month',now() at time zone 'America/Sao_Paulo')+interval '1 month') at time zone 'America/Sao_Paulo';
 select jsonb_build_object('meta_brl',p_meta,'recebimentos_aprovados_brl',coalesce(sum(valor),0),
 'quantidade',count(*),'ticket_medio_brl',round(avg(valor),2),
 'percentual_meta',round(coalesce(sum(valor),0)*100/p_meta,2),'inicio',inicio,'fim_exclusivo',fim)
 into r from public.pagamentos where status='aprovado' and moeda='BRL' and pago_em>=inicio and pago_em<fim;
 return r;
end $$;
revoke all on function public.crm_indicadores_comerciais(numeric) from public,anon;
grant execute on function public.crm_indicadores_comerciais(numeric) to authenticated;
commit;
