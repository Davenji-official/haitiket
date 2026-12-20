-- Lecture seule : à exécuter si « new row violates row-level security policy » persiste à la publication Bazar,
-- puis m'envoyer le résultat (3 tableaux).
select 'politique' as type, tablename, policyname, cmd, with_check from pg_policies where tablename in ('products','product_media','product_variants','product_stock_movements') order by tablename, policyname;
select 'trigger' as type, tgname, tgrelid::regclass::text as table_name from pg_trigger where tgrelid in ('public.products'::regclass) and not tgisinternal;
select 'boutiques de l''utilisateur connecté' as type, id, name, kind, status from public.shops where owner_id = auth.uid();
