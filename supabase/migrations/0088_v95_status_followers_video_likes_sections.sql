-- HAITIKET V95 — à appliquer APRÈS 0087. Idempotent.
-- 1. Status : tout vendeur (boutique officielle, boutique pro, Bazar) peut publier ; visibles uniquement par les abonnés de la boutique (et son propriétaire) ;
--    les abonnés peuvent aimer, répondre et repartager ; vidéo acceptée.
-- 2. Sections de l'accueil : « Voir plus » (30 jours) par flux.
-- 3. Bazar : rappel au vendeur quand une commande avec livraison est payée.

-- ===== 1. STATUS =====
-- Un seul critère d'éligibilité : la boutique est active (plus de forfait exigé).
create or replace function public._status_eligible_v94(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.shops s where s.id = p_shop and s.status = 'active') $$;
revoke all on function public._status_eligible_v94(uuid) from public, anon, authenticated;

alter table public.shop_statuses drop constraint if exists shop_statuses_kind_check;
alter table public.shop_statuses add constraint shop_statuses_kind_check check (kind in ('photo','text','video'));

-- Stockage des photos / vidéos de status
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('shop-status', 'shop-status', true, 31457280, array['image/jpeg','image/png','image/webp','video/mp4','video/webm','video/quicktime'])
on conflict (id) do update set public = true, file_size_limit = 31457280, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists shop_status_read on storage.objects;
create policy shop_status_read on storage.objects for select using (bucket_id = 'shop-status');
drop policy if exists shop_status_insert on storage.objects;
create policy shop_status_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'shop-status' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists shop_status_delete on storage.objects;
create policy shop_status_delete on storage.objects for delete to authenticated
  using (bucket_id = 'shop-status' and owner = auth.uid());

create table if not exists public.status_likes (
  status_id uuid not null references public.shop_statuses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (status_id, user_id)
);
create table if not exists public.status_replies (
  id uuid primary key default gen_random_uuid(),
  status_id uuid not null references public.shop_statuses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 500),
  created_at timestamptz not null default now()
);
create index if not exists status_replies_idx on public.status_replies(status_id, created_at);
alter table public.status_likes enable row level security;
alter table public.status_replies enable row level security;
revoke all on public.status_likes, public.status_replies from anon, authenticated;

create or replace function public._can_see_status_v95(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and public._status_eligible_v94(p_shop) and (
    exists (select 1 from public.shops s where s.id = p_shop and s.owner_id = auth.uid())
    or exists (select 1 from public.shop_follows f where f.shop_id = p_shop and f.user_id = auth.uid())) $$;
revoke all on function public._can_see_status_v95(uuid) from public, anon, authenticated;

drop function if exists public.post_shop_status_v94(uuid,text,text,text,text,text,uuid,boolean);
create or replace function public.post_shop_status_v94(p_shop uuid, p_kind text, p_body text, p_bg text, p_media text, p_link text, p_product uuid, p_allow_reshare boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_body text := nullif(btrim(coalesce(p_body, '')), ''); v_media text := nullif(btrim(coalesce(p_media, '')), ''); v_link text := nullif(btrim(coalesce(p_link, '')), '');
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  if not public._status_eligible_v94(p_shop) then raise exception 'Votre boutique ou votre Bazar doit être actif pour publier un status'; end if;
  if p_kind not in ('photo','text','video') then raise exception 'Type de status invalide'; end if;
  if p_kind in ('photo','video') and (v_media is null or v_media !~* '^https://') then raise exception 'Ajoutez une photo ou une vidéo'; end if;
  if p_kind = 'text' and v_body is null then raise exception 'Écrivez un texte'; end if;
  if v_body is not null and char_length(v_body) > 300 then raise exception 'Texte limité à 300 caractères'; end if;
  if v_link is not null and v_link !~* '^https://' then raise exception 'Le lien doit commencer par https://'; end if;
  if p_product is not null and not exists (select 1 from public.products where id = p_product and shop_id = p_shop and status = 'published') then raise exception 'Produit invalide'; end if;
  if (select count(*) from public.shop_statuses where shop_id = p_shop and expires_at > now()) >= 15 then raise exception 'Maximum 15 status actifs : supprimez-en un'; end if;
  insert into public.shop_statuses(shop_id, kind, body, bg_color, media_url, link_url, product_id, allow_reshare)
  values (p_shop, p_kind, v_body, nullif(p_bg, ''), v_media, v_link, p_product, coalesce(p_allow_reshare, false)) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.post_shop_status_v94(uuid,text,text,text,text,text,uuid,boolean) from public, anon;
grant execute on function public.post_shop_status_v94(uuid,text,text,text,text,text,uuid,boolean) to authenticated;

-- Boutiques dont l'utilisateur voit les status : celles qu'il suit + les siennes.
create or replace function public.list_status_shops_v94() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.mine desc, x.latest desc), '[]'::jsonb) from (
    select s.id as shop_id, s.name, s.logo_url, s.kind, coalesce(s.is_official, false) as is_official, count(t.id) as n, max(t.created_at) as latest, (s.owner_id = auth.uid()) as mine
    from public.shops s join public.shop_statuses t on t.shop_id = s.id and t.expires_at > now()
    where auth.uid() is not null and public._can_see_status_v95(s.id)
    group by s.id) x $$;
revoke all on function public.list_status_shops_v94() from public, anon;
grant execute on function public.list_status_shops_v94() to authenticated;

create or replace function public.shop_statuses_v94(p_shop uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public._can_see_status_v95(p_shop) then coalesce((
    select jsonb_agg(to_jsonb(t) || jsonb_build_object(
        'likes', (select count(*) from public.status_likes l where l.status_id = t.id),
        'liked', exists (select 1 from public.status_likes l where l.status_id = t.id and l.user_id = auth.uid()),
        'replies', (select count(*) from public.status_replies r where r.status_id = t.id),
        'mine', exists (select 1 from public.shops s where s.id = t.shop_id and s.owner_id = auth.uid())) order by t.created_at)
    from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb) else '[]'::jsonb end $$;
revoke all on function public.shop_statuses_v94(uuid) from public, anon;
grant execute on function public.shop_statuses_v94(uuid) to authenticated;

create or replace function public.my_shop_statuses_v94(p_shop uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object(
      'likes', (select count(*) from public.status_likes l where l.status_id = t.id),
      'replies', (select count(*) from public.status_replies r where r.status_id = t.id)) order by t.created_at desc)
    from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb);
end $$;

create or replace function public.like_status_v95(p_status uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare v_shop uuid; v_owner uuid; v_name text;
begin
  select shop_id into v_shop from public.shop_statuses where id = p_status and expires_at > now();
  if v_shop is null or not public._can_see_status_v95(v_shop) then raise exception 'Status indisponible'; end if;
  if exists (select 1 from public.status_likes where status_id = p_status and user_id = auth.uid()) then
    delete from public.status_likes where status_id = p_status and user_id = auth.uid();
    return false;
  end if;
  insert into public.status_likes(status_id, user_id) values (p_status, auth.uid());
  select owner_id into v_owner from public.shops where id = v_shop;
  select coalesce(nullif(display_name,''), 'Un abonné') into v_name from public.profiles where id = auth.uid();
  if v_owner is not null and v_owner <> auth.uid() then
    begin insert into public.notifications(user_id, kind, title, body) values (v_owner, 'info', '❤️ Votre status a été aimé', v_name || ' a aimé votre status.'); exception when others then null; end;
  end if;
  return true;
end $$;
revoke all on function public.like_status_v95(uuid) from public, anon;
grant execute on function public.like_status_v95(uuid) to authenticated;

create or replace function public.reply_status_v95(p_status uuid, p_body text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_shop uuid; v_owner uuid; v_id uuid; v_name text;
begin
  select shop_id into v_shop from public.shop_statuses where id = p_status and expires_at > now();
  if v_shop is null or not public._can_see_status_v95(v_shop) then raise exception 'Status indisponible'; end if;
  insert into public.status_replies(status_id, user_id, body) values (p_status, auth.uid(), btrim(p_body)) returning id into v_id;
  select owner_id into v_owner from public.shops where id = v_shop;
  select coalesce(nullif(display_name,''), 'Un abonné') into v_name from public.profiles where id = auth.uid();
  if v_owner is not null and v_owner <> auth.uid() then
    begin insert into public.notifications(user_id, kind, title, body) values (v_owner, 'info', '💬 Réponse à votre status', v_name || ' : ' || left(btrim(p_body), 120)); exception when others then null; end;
  end if;
  return v_id;
end $$;
revoke all on function public.reply_status_v95(uuid, text) from public, anon;
grant execute on function public.reply_status_v95(uuid, text) to authenticated;

create or replace function public.status_replies_v95(p_status uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_shop uuid;
begin
  select shop_id into v_shop from public.shop_statuses where id = p_status;
  if v_shop is null or not exists (select 1 from public.shops where id = v_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'body', r.body, 'created_at', r.created_at, 'name', coalesce(nullif(p.display_name,''), 'Abonné')) order by r.created_at)
    from public.status_replies r left join public.profiles p on p.id = r.user_id where r.status_id = p_status), '[]'::jsonb);
end $$;
revoke all on function public.status_replies_v95(uuid) from public, anon;
grant execute on function public.status_replies_v95(uuid) to authenticated;

-- Repartage : tout abonné qui possède une boutique ou un Bazar actif peut republier un status repartageable.
create or replace function public.reshare_status_v94(p_status uuid, p_shop uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare src public.shop_statuses; v_id uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  if not public._status_eligible_v94(p_shop) then raise exception 'Votre boutique ou votre Bazar doit être actif'; end if;
  select * into src from public.shop_statuses where id = p_status and expires_at > now();
  if src.id is null or not src.allow_reshare then raise exception 'Ce status ne peut pas être repartagé'; end if;
  if not public._can_see_status_v95(src.shop_id) then raise exception 'Abonnez-vous à cette boutique pour repartager ses status'; end if;
  if src.shop_id = p_shop then raise exception 'C’est déjà votre status'; end if;
  select name into v_name from public.shops where id = src.shop_id;
  insert into public.shop_statuses(shop_id, kind, body, bg_color, media_url, link_url, product_id, allow_reshare, source_status_id, source_shop_name)
  values (p_shop, src.kind, src.body, src.bg_color, src.media_url, src.link_url, src.product_id, false, src.id, v_name) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.reshare_status_v94(uuid, uuid) from public, anon;
grant execute on function public.reshare_status_v94(uuid, uuid) to authenticated;

-- ===== 2. SECTIONS DE L'ACCUEIL (« Voir plus ») =====
create or replace function public.home_section_v95(p_section text, p_value text default null, p_days integer default 30, p_limit integer default 120)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb; v_days integer := greatest(1, least(coalesce(p_days, 30), 365)); v_lim integer := greatest(10, least(coalesce(p_limit, 120), 200));
begin
  if p_section = 'official' then
    select coalesce(jsonb_agg(x.id), '[]'::jsonb) into r from (select v.id from public._hf_visible_v94() v join public.products p on p.id = v.id
      where v.is_off and p.created_at > now() - make_interval(days => v_days) order by p.created_at desc limit v_lim) x;
    if jsonb_array_length(r) = 0 then
      select coalesce(jsonb_agg(x.id), '[]'::jsonb) into r from (select v.id from public._hf_visible_v94() v join public.products p on p.id = v.id where v.is_off order by p.created_at desc limit v_lim) x;
    end if;
  elsif p_section = 'best' then
    select coalesce(jsonb_agg(x.id), '[]'::jsonb) into r from (
      select oi.product_id as id from public.order_items oi join public.orders o on o.id = oi.order_id
        and o.created_at > now() - make_interval(days => v_days) and o.status not in ('PENDING_PAYMENT','CANCELLED')
        join public._hf_visible_v94() v on v.id = oi.product_id
      group by oi.product_id order by sum(oi.qty) desc limit v_lim) x;
  elsif p_section = 'category' then
    select coalesce(jsonb_agg(x.id), '[]'::jsonb) into r from (select v.id from public._hf_visible_v94() v join public.products p on p.id = v.id
      join public.categories c on c.id = p.category_id where c.name = p_value and p.created_at > now() - make_interval(days => v_days) order by p.created_at desc limit v_lim) x;
  elsif p_section = 'new' then
    select coalesce(jsonb_agg(x.id), '[]'::jsonb) into r from (select v.id from public._hf_visible_v94() v join public.products p on p.id = v.id
      where p.created_at > now() - make_interval(days => v_days) order by p.created_at desc limit v_lim) x;
  else
    raise exception 'Section inconnue';
  end if;
  return r;
end $$;
revoke all on function public.home_section_v95(text, text, integer, integer) from public;
grant execute on function public.home_section_v95(text, text, integer, integer) to anon, authenticated;

-- ===== 3. BAZAR : RAPPEL AU VENDEUR =====
create or replace function public._trg_bazar_paid_reminder_v95() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_kind text;
begin
  if new.status = 'PAID' and old.status is distinct from 'PAID' and new.delivery_mode = 'delivery' then
    select s.owner_id, s.kind into v_owner, v_kind from public.shops s where s.id = new.shop_id;
    if v_kind = 'personal' and v_owner is not null then
      begin
        insert into public.notifications(user_id, kind, title, body, ref)
        values (v_owner, 'order', 'Commande Bazar avec livraison HAITIKET', 'Préparez l’article puis marquez la commande « Prête » : les livreurs seront alertés à ce moment-là.', new.id);
      exception when others then null; end;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists orders_bazar_paid_reminder_v95 on public.orders;
create trigger orders_bazar_paid_reminder_v95 after update of status on public.orders for each row execute function public._trg_bazar_paid_reminder_v95();
