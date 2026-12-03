-- Controle para a reversao pos-COMMIT do candidato de 53 etapas.
-- Reverter o DDL ou substituir o banco pelo backup pode apagar o historico
-- e reabilitar notificacoes com efeito externo indeterminado.
DO $bloqueio$
BEGIN
 RAISE EXCEPTION 'Reversao pos-COMMIT bloqueada: preservar dados, contratos e quarentena'
  USING ERRCODE='55000';
END $bloqueio$;
