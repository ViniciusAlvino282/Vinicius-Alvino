-- Reversão operacional M08. Executar com o proprietário do pacote de migrations.
-- Preserva notificações, trilha de decisões e confirmações de transportes iniciados.
BEGIN;
SELECT magika_private.marcos_mudar_modo('pausado');
COMMIT;
