-- Proposta local: paginação de pagamentos sem alterar o contrato do snapshot.
begin;
create or replace function public.crm_pagamentos_pagina(p_limite integer default 50,p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare r jsonb;
begin
 if auth.uid() is null or coalesce(magika_private.perfil(),'') not in ('administrador','operador') then
  raise exception 'Acesso negado' using errcode='42501';
 end if;
 if p_limite is null or p_limite not between 1 and 200 or p_offset is null or p_offset not between 0 and 100000 then
  raise exception 'Paginação inválida' using errcode='22023';
 end if;
 select jsonb_build_object('itens',coalesce(jsonb_agg(to_jsonb(x) order by x.comprado_em desc nulls last,x.registrado_em desc,x.pagamento_id),'[]'::jsonb),'limite',p_limite,'offset',p_offset)
 into r from (
 select p.id pagamento_id,p.aluno_id,a.nome aluno,p.produto_id,coalesce(pr.nome,'Produto não vinculado') produto,p.matricula_id,p.valor,p.moeda,p.status,p.provedor,p.referencia_externa,p.comprado_em,p.pago_em,p.created_at registrado_em
 from public.pagamentos p join public.alunos a on a.id=p.aluno_id left join public.produtos pr on pr.id=p.produto_id
 order by p.comprado_em desc nulls last,p.created_at desc,p.id limit p_limite offset p_offset
 ) x;
 return r;
end $$;
revoke all on function public.crm_pagamentos_pagina(integer,integer) from public,anon;
grant execute on function public.crm_pagamentos_pagina(integer,integer) to authenticated;
commit;
