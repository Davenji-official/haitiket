-- Lecture seule. Pourquoi les livreurs ne sont pas alertés pour une commande Bazar ?
-- Remplacez NUMERO_DE_COMMANDE.
select o.id, o.status as commande, o.delivery_mode, s.kind as type_vendeur, s.lat, s.lng,
       (select count(*) from public.delivery_jobs j where j.order_id = o.id) as missions,
       (select count(*) from public.notifications n where n.kind = 'job' and n.ref in (select id from public.delivery_jobs j where j.order_id = o.id)) as alertes_envoyees,
       (select count(*) from public.courier_status cs where cs.available) as livreurs_disponibles
from public.orders o join public.shops s on s.id = o.shop_id where o.id = 'NUMERO_DE_COMMANDE'::uuid;
-- Si missions = 0 : la commande n'est pas passée à « Prête à récupérer » (le vendeur doit appuyer sur « Prête »).
-- Si missions > 0 et alertes_envoyees = 0 : aucun livreur disponible/approuvé au moment de la mission.
