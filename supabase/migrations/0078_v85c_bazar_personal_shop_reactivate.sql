-- HAITIKET V85c — à appliquer APRÈS 0077. Idempotent.
-- Cause probable de « new row violates row-level security policy for table "products" » au Bazar :
-- la boutique personnelle Bazar existait mais n'était plus « active » (fermée/en attente après vos tests de suppression),
-- et ensure_personal_shop la renvoyait telle quelle ; la règle d'insertion des produits exige une boutique active.
create or replace function public.ensure_personal_shop(p_city text) returns uuid
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sid uuid; nm text; st text;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  select id, status into sid, st from public.shops where owner_id = uid and kind = 'personal' order by (status = 'active') desc, created_at limit 1;
  if sid is not null then
    if st = 'active' then return sid; end if;
    if st in ('closed','pending','paused','inactive','archived') then
      update public.shops set status = 'active',
             city = coalesce(nullif(trim(p_city), ''), city)
       where id = sid;
      return sid;
    end if;
    raise exception 'Votre espace Bazar est suspendu : contactez le support.';
  end if;
  select coalesce(nullif(trim(display_name), ''), 'Vendeur') into nm from public.profiles where id = uid;
  insert into public.shops(owner_id, name, city, status, kind)
  values (uid, 'Bazar · ' || coalesce(nm, 'Vendeur') , nullif(trim(p_city), ''), 'active', 'personal') returning id into sid;
  return sid;
end $$;
grant execute on function public.ensure_personal_shop(text) to authenticated;

-- Répare tout de suite les boutiques personnelles Bazar non actives (hors suspension).
update public.shops set status = 'active' where kind = 'personal' and status in ('closed','pending','paused','inactive','archived');
