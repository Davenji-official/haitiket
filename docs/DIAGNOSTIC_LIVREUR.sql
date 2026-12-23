-- Lecture seule. À exécuter pour une commande où « le produit est déjà en route » alors que le livreur n'a pas collecté.
-- Remplacez le numéro de commande.
select j.id as job_id, j.status as job_status, j.courier_id, j.assigned_at, o.status as order_status, o.delivery_due_at
from public.delivery_jobs j join public.orders o on o.id = j.order_id
where o.id = 'NUMERO_DE_COMMANDE'::uuid;
