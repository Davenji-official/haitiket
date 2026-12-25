-- HAITIKET V94 — à appliquer APRÈS 0086. Idempotent.
-- 1. Flux d'accueil : produits de boutiques et de Bazars différents à chaque ouverture, produits de la boutique officielle toujours présents,
--    plus vendus, produits liés aux recherches fréquentes.
-- 2. Suppression d'un produit (Bazar ou boutique) : plus aucun garde-fou ne peut la bloquer.
-- 3. Status de boutique (photo, texte, lien, produit, repartage) : réservé à la boutique officielle et aux boutiques pro au forfait payé.

-- ===== 1. FLUX D'ACCUEIL =====
create or replace function public._hf_visible_v94() returns table(id uuid, shop_id uuid, is_off boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.shop_id, coalesce(s.is_official, false)
  from public.products p join public.shops s on s.id = p.shop_id
  where p.status = 'published' and p.stock > 0 and s.status = 'active'
    and ((p.source = 'bazar' and p.paid_until > now()) or (p.source <> 'bazar' and public.shop_plan_ok(s.id))) $$;
revoke all on function public._hf_visible_v94() from public, anon, authenticated;

create or replace function public.home_feed_v94(p_limit integer default 60) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_official jsonb; v_best jsonb; v_trend jsonb; v_rand jsonb; v_lim integer := greatest(8, least(coalesce(p_limit, 60), 120));
begin
  select coalesce(jsonb_agg(x.id), '[]'::jsonb) into v_official from (select v.id from public._hf_visible_v94() v where v.is_off order by random() limit 8) x;

  select coalesce(jsonb_agg(x.id), '[]'::jsonb) into v_best from (
    select oi.product_id as id from public.order_items oi
      join public.orders o on o.id = oi.order_id and o.created_at > now() - interval '30 days' and o.status not in ('PENDING_PAYMENT','CANCELLED')
      join public._hf_visible_v94() v on v.id = oi.product_id
    group by oi.product_id order by sum(oi.qty) desc limit 10) x;

  select coalesce(jsonb_agg(x.id), '[]'::jsonb) into v_trend from (
    select distinct v.id from public._hf_visible_v94() v join public.products p on p.id = v.id
    join (select q from public.search_log where created_at > now() - interval '14 days' group by q order by count(*) desc limit 5) t on lower(p.name) like '%' || t.q || '%'
    limit 8) x;

  select coalesce(jsonb_agg(x.id), '[]'::jsonb) into v_rand from (
    select r.id from (select v.id, row_number() over (partition by v.shop_id order by random()) rn from public._hf_visible_v94() v) r
    where r.rn <= 2 order by random() limit v_lim) x;

  return jsonb_build_object('official', v_official, 'best', v_best, 'trending', v_trend, 'random', v_rand);
end $$;
revoke all on function public.home_feed_v94(integer) from public;
grant execute on function public.home_feed_v94(integer) to anon, authenticated;

-- ===== 2. SUPPRESSION D'UN PRODUIT =====
create or replace function public.remove_product_v57(p_product uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_found uuid; v_official boolean;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  select p.id, coalesce(s.is_official, false) into v_found, v_official
  from public.products p join public.shops s on s.id = p.shop_id
  where p.id = p_product and (s.owner_id = auth.uid() or (coalesce(s.is_official, false) and public.admin_unlocked()))
  for update of p;
  if v_found is null then raise exception 'Produit introuvable ou accès refusé'; end if;
  perform set_config('haitiket.system', '1', true); -- aucun contrôle de publication ne doit bloquer un retrait
  update public.products set status = 'removed', updated_at = now() where id = p_product and status <> 'removed';
  if v_official then
    insert into public.admin_audit_logs(actor, action, resource, resource_id, reason)
    values (auth.uid(), 'remove_official_product', 'product', p_product, 'Produit officiel retiré du catalogue');
  end if;
  return jsonb_build_object('product_id', p_product, 'status', 'removed');
end $$;
revoke all on function public.remove_product_v57(uuid) from public, anon;
grant execute on function public.remove_product_v57(uuid) to authenticated;

-- ===== 3. STATUS DE BOUTIQUE =====
create table if not exists public.shop_statuses (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.shops(id) on delete cascade,
  kind text not null check (kind in ('photo','text')),
  body text, bg_color text, media_url text, link_url text,
  product_id uuid references public.products(id) on delete set null,
  allow_reshare boolean not null default false,
  source_status_id uuid references public.shop_statuses(id) on delete set null,
  source_shop_name text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '24 hours')
);
create index if not exists shop_statuses_active_idx on public.shop_statuses(shop_id, expires_at desc);
alter table public.shop_statuses enable row level security;
revoke all on public.shop_statuses from anon, authenticated;

create or replace function public._status_eligible_v94(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.shops s where s.id = p_shop and s.status = 'active'
    and (coalesce(s.is_official, false) or s.kind = 'platform' or (s.kind = 'pro' and s.plan_paid_until > now()))) $$;
revoke all on function public._status_eligible_v94(uuid) from public, anon, authenticated;

create or replace function public.post_shop_status_v94(p_shop uuid, p_kind text, p_body text, p_bg text, p_media text, p_link text, p_product uuid, p_allow_reshare boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_body text := nullif(btrim(coalesce(p_body, '')), ''); v_media text := nullif(btrim(coalesce(p_media, '')), ''); v_link text := nullif(btrim(coalesce(p_link, '')), '');
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  if not public._status_eligible_v94(p_shop) then raise exception 'status_requires_pro_plan'; end if;
  if p_kind not in ('photo','text') then raise exception 'Type de status invalide'; end if;
  if p_kind = 'photo' and (v_media is null or v_media !~* '^https://') then raise exception 'Ajoutez une photo'; end if;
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

create or replace function public.delete_shop_status_v94(p_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  delete from public.shop_statuses x using public.shops s where x.id = p_id and s.id = x.shop_id and s.owner_id = auth.uid();
  return found;
end $$;
revoke all on function public.delete_shop_status_v94(uuid) from public, anon;
grant execute on function public.delete_shop_status_v94(uuid) to authenticated;

create or replace function public.list_status_shops_v94() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(x order by x.is_official desc, x.latest desc), '[]'::jsonb) from (
    select s.id as shop_id, s.name, s.logo_url, s.kind, coalesce(s.is_official, false) as is_official, count(t.id) as n, max(t.created_at) as latest
    from public.shops s join public.shop_statuses t on t.shop_id = s.id and t.expires_at > now()
    where public._status_eligible_v94(s.id)
    group by s.id) x $$;
revoke all on function public.list_status_shops_v94() from public;
grant execute on function public.list_status_shops_v94() to anon, authenticated;

create or replace function public.shop_statuses_v94(p_shop uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public._status_eligible_v94(p_shop) then coalesce((select jsonb_agg(to_jsonb(t) order by t.created_at) from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb) else '[]'::jsonb end $$;
revoke all on function public.shop_statuses_v94(uuid) from public;
grant execute on function public.shop_statuses_v94(uuid) to anon, authenticated;

create or replace function public.my_shop_statuses_v94(p_shop uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(to_jsonb(t) order by t.created_at desc) from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb);
end $$;
revoke all on function public.my_shop_statuses_v94(uuid) from public, anon;
grant execute on function public.my_shop_statuses_v94(uuid) to authenticated;

create or replace function public.reshare_status_v94(p_status uuid, p_shop uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare src public.shop_statuses; v_id uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  if not public._status_eligible_v94(p_shop) then raise exception 'status_requires_pro_plan'; end if;
  select * into src from public.shop_statuses where id = p_status and expires_at > now();
  if src.id is null or not src.allow_reshare then raise exception 'Ce status ne peut pas être repartagé'; end if;
  if src.shop_id = p_shop then raise exception 'C’est déjà votre status'; end if;
  select name into v_name from public.shops where id = src.shop_id;
  insert into public.shop_statuses(shop_id, kind, body, bg_color, media_url, link_url, product_id, allow_reshare, source_status_id, source_shop_name)
  values (p_shop, src.kind, src.body, src.bg_color, src.media_url, src.link_url, src.product_id, false, src.id, v_name) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.reshare_status_v94(uuid, uuid) from public, anon;
grant execute on function public.reshare_status_v94(uuid, uuid) to authenticated;

do $$ begin perform cron.unschedule('haitiket-status-cleanup-v94'); exception when others then null; end $$;
do $$ begin perform cron.schedule('haitiket-status-cleanup-v94', '17 * * * *', $c$delete from public.shop_statuses where expires_at < now() - interval '1 day'$c$);
exception when others then raise notice 'pg_cron indisponible : les anciens status expirés ne sont pas nettoyés (ils restent invisibles).'; end $$;
