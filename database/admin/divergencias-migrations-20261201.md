# Divergências textuais das migrations

Comparação somente leitura; não executar como patch.

## 20261117220000_criacao_grupo_whatsapp_por_turma.sql vs 20261119224344

```diff
- 14: on conflict (turma_id, grupo_whatsapp_id)
- 15: do update
- 16: set ativo = excluded.ativo,
- 17:     updated_at = pg_catalog.now()
- 18: where turmas_grupos_whatsapp.ativo is distinct from excluded.ativo;
+ 14: on conflict (turma_id, grupo_whatsapp_id) do nothing;
```

## 20261117235959_concessoes_confirmacao_reconciliacao_v2.sql vs 20261119224350

```diff
- 117:   -- turmas_grupos_whatsapp é a relação canônica. grupos_whatsapp.turma_id
- 118:   -- permanece apenas por compatibilidade e pode ser NULL em grupos criados
- 119:   -- automaticamente ou compartilhados entre turmas.
- 120:   if (v_produto.turma_id is not null or v_produto.curso_id is not null)
+ 117:   if v_produto.turma_id is not null
+ 118:      and v_grupo.turma_id is distinct from v_produto.turma_id then
+ 119:     raise exception 'O produto não corresponde à turma do grupo informado.';
+ 120:   end if;
+ 121: 
+ 122:   if v_produto.curso_id is not null
- 123:        from public.turmas_grupos_whatsapp tg
- 124:        join public.turmas t on t.id = tg.turma_id
- 125:        where tg.grupo_whatsapp_id = p_grupo_id
- 126:          and tg.ativo = true
- 127:          and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
- 128:          and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
+ 125:        from public.turmas t
+ 126:        where t.id = v_grupo.turma_id
+ 127:          and t.curso_id = v_produto.curso_id
- 130:     raise exception 'O produto não corresponde a uma turma ativa vinculada ao grupo informado.';
+ 129:     raise exception 'O produto não corresponde ao curso do grupo informado.';
- 266:   on conflict on constraint operacoes_grupo_whatsapp_pagamento_grupo_acao_key do nothing;
+ 265:   on conflict (pagamento_id, grupo_id, acao) do nothing;
+ 430:     join public.grupos_whatsapp g on g.id = pa.grupo_id
+ 431:     left join public.turmas t on t.id = g.turma_id
- 435:       and (
- 436:         (v_produto.turma_id is null and v_produto.curso_id is null)
- 437:         or exists (
- 438:           select 1
- 439:           from public.turmas_grupos_whatsapp tg
- 440:           join public.turmas t on t.id = tg.turma_id
- 441:           where tg.grupo_whatsapp_id = pa.grupo_id
- 442:             and tg.ativo = true
- 443:             and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
- 444:             and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
- 445:         )
- 446:       )
+ 436:       and (v_produto.turma_id is null or t.id = v_produto.turma_id)
+ 437:       and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
- 863:     -- A ativação do produto é exigida no registro da compra. Uma desativação
- 864:     -- posterior não invalida um pagamento aprovado nem impede sua entrega.
- 868:       and tipo = 'periodo_acesso';
+ 857:       and tipo = 'periodo_acesso'
+ 858:       and ativo = true;
- 871:       raise exception 'Produto de renovação não encontrado ou incompatível.';
+ 861:       raise exception 'Produto de renovação inválido ou inativo.';
- 897:     from public.turmas_grupos_whatsapp tg
- 898:     join public.turmas t on t.id = tg.turma_id
- 899:     where tg.grupo_whatsapp_id = v_op.grupo_id
- 900:       and tg.ativo = true
- 901:       and (v_produto.turma_id is null or tg.turma_id = v_produto.turma_id)
- 902:       and (v_produto.curso_id is null or t.curso_id = v_produto.curso_id)
- 903:     order by tg.created_at, tg.id
- 904:     limit 1;
+ 887:     from public.grupos_whatsapp g
+ 888:     left join public.turmas t on t.id = g.turma_id
+ 889:     where g.id = v_op.grupo_id;
+ 1232:          and pr.ativo = true
- 1255:           and (pg.grupo_id is null or pg.grupo_id = v_op.grupo_id)
```
