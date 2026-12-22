-- HAITIKET V88 — à appliquer APRÈS 0080. Idempotent.
-- 1. Les commandes Bazar avec livraison HAITIKET sont de nouveau proposées aux livreurs (retour à la règle d'origine :
--    l'acheteur choisit retrait chez le particulier ou livraison HAITIKET, comme en boutique).
-- 2. Suggestions de recherche (produits, rayons, boutiques, Bazar) et recherches tendance.
-- 3. Tableau de bord boutique professionnelle.

-- ===== 1. LIVRAISON BAZAR =====
create or replace function public.list_open_jobs_v80()
returns table(id uuid, order_id uuid, pickup_area text, pay_minor bigint, currency text, created_at timestamptz,
              delivery_kind text, delivery_speed text, promised_minutes integer, items_count bigint, items_preview text, distance_km numeric, shop_name text,
              weight_class text, is_attached boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_lat double precision; v_lng double precision; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'Connexion requise'; end if;
  if not public._is_approved_courier() then raise exception 'Candidature non approuvée'; end if;
  select cs.lat, cs.lng, cs.location_updated_at into v_lat, v_lng, v_updated from public.courier_status cs where cs.user_id = v_uid and cs.available = true;
  if v_lat is null or v_lng is null or v_updated is null or v_updated < now() - public._gps_max_age() then return; end if;
  return query
  select j.id, j.order_id, j.pickup_area, j.pay_minor, j.currency, j.created_at,
         o.delivery_kind, o.delivery_speed, o.promised_minutes,
         (select count(*) from public.order_items i where i.order_id = o.id),
         (select string_agg(i.qty || '× ' || i.name, ', ') from public.order_items i where i.order_id = o.id),
         case when s.lat is null or s.lng is null then null else round(public._km(s.lat, s.lng, v_lat, v_lng)::numeric, 1) end,
         s.name,
         (select case max(case p.weight_class when 'very_heavy' then 4 when 'heavy' then 3 when 'medium' then 2 else 1 end) when 4 then 'very_heavy' when 3 then 'heavy' when 2 then 'medium' else 'light' end
            from public.order_items i join public.products p on p.id = i.product_id where i.order_id = o.id),
         exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id))
  from public.delivery_jobs j
  join public.orders o on o.id = j.order_id
  join public.shops s on s.id = o.shop_id
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and s.status = 'active'
    and (s.lat is null or s.lng is null or public._km(s.lat, s.lng, v_lat, v_lng) <= 25.0)
    and not exists (select 1 from public.delivery_job_declines d where d.job_id = j.id and d.courier_id = v_uid)
    and (s.courier_mode = 'open'
         or exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id))
         or (s.courier_mode = 'attached_first' and j.created_at < now() - interval '10 minutes'))
  order by (o.delivery_speed = 'immediate') desc, j.created_at desc limit 50;
end $$;
revoke all on function public.list_open_jobs_v80() from public, anon;
grant execute on function public.list_open_jobs_v80() to authenticated;

create or replace function public._trg_new_job() returns trigger language plpgsql security definer set search_path = public as $$
declare v_lat double precision; v_lng double precision; v_radius double precision; v_n integer; v_speed text; v_title text; v_body text; v_mode text; v_shop uuid; v_cust uuid;
begin
  select s.lat, s.lng, o.delivery_speed, s.courier_mode, s.id, o.customer_id into v_lat, v_lng, v_speed, v_mode, v_shop, v_cust
  from public.orders o join public.shops s on s.id = o.shop_id where o.id = new.order_id;
  select coalesce(nullif((select value from public.platform_settings where key = 'courier_alert_radius_km'),'')::double precision, 15) into v_radius;
  v_title := case when v_speed = 'immediate' then '⚡ Mission IMMÉDIATE : colis prêt' else 'Colis prêt : proposez votre prix' end;
  v_body := 'Un colis est prêt à être collecté chez ' || coalesce(new.pickup_area, 'la boutique') || '. Proposez votre prix et votre délai.';
  insert into public.notifications(user_id, kind, title, body, ref)
  select cs.user_id, 'job', v_title, v_body, new.id from public.courier_status cs
  where cs.available and exists (select 1 from public.courier_applications a where a.user_id = cs.user_id and a.status = 'approved')
    and (coalesce(v_mode, 'open') = 'open' or exists (select 1 from public.attached_couriers ac where ac.courier_id = cs.user_id and (ac.owner_shop = v_shop or ac.owner_user = v_cust)))
    and (v_lat is null or cs.lat is null or cs.location_updated_at < now() - interval '30 minutes' or public._km(v_lat, v_lng, cs.lat, cs.lng) <= v_radius);
  get diagnostics v_n = row_count;
  if v_n = 0 and coalesce(v_mode, 'open') = 'open' then
    insert into public.notifications(user_id, kind, title, body, ref)
    select cs.user_id, 'job', v_title, v_body, new.id from public.courier_status cs
    where cs.available and exists (select 1 from public.courier_applications a where a.user_id = cs.user_id and a.status = 'approved');
  end if;
  return new;
end $$;

-- ===== 2. RECHERCHE =====
create table if not exists public.search_log (
  id bigserial primary key,
  q text not null,
  user_id uuid,
  created_at timestamptz not null default now()
);
create index if not exists search_log_created_idx on public.search_log(created_at desc);
alter table public.search_log enable row level security;
revoke all on public.search_log from anon, authenticated;

create or replace function public.log_search_v88(p_q text) returns void
language plpgsql security definer set search_path = public as $$
declare v text := lower(btrim(regexp_replace(coalesce(p_q, ''), '\s+', ' ', 'g')));
begin
  if char_length(v) < 3 or char_length(v) > 60 then return; end if;
  if v ~ '[@0-9]{6,}' then return; end if; -- jamais d'e-mail ni de numéro de téléphone
  insert into public.search_log(q, user_id) values (v, auth.uid());
end $$;
revoke all on function public.log_search_v88(text) from public;
grant execute on function public.log_search_v88(text) to anon, authenticated;

create or replace function public.search_suggestions_v88(p_q text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v text := btrim(coalesce(p_q, '')); v_like text; r jsonb;
begin
  v_like := '%' || replace(replace(replace(lower(v), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  select jsonb_build_object(
    'products', case when char_length(v) < 2 then '[]'::jsonb else coalesce((select jsonb_agg(x) from (
        select p.id, p.name, p.source from public.products p join public.shops s on s.id = p.shop_id
        where p.status = 'published' and p.stock > 0 and lower(p.name) like v_like escape '\'
          and (p.source = 'marketplace' or p.paid_until > now()) and s.status = 'active'
        order by p.is_featured desc nulls last, p.created_at desc limit 5) x), '[]'::jsonb) end,
    'categories', case when char_length(v) < 2 then '[]'::jsonb else coalesce((select jsonb_agg(c.name) from (
        select name from public.categories where active and lower(name) like v_like escape '\' order by name limit 4) c), '[]'::jsonb) end,
    'shops', case when char_length(v) < 2 then '[]'::jsonb else coalesce((select jsonb_agg(x) from (
        select s.id, s.name, s.kind from public.shops s where s.status = 'active' and lower(s.name) like v_like escape '\' order by s.name limit 4) x), '[]'::jsonb) end,
    'trending', coalesce((select jsonb_agg(t.q) from (
        select q from public.search_log where created_at > now() - interval '14 days' and (char_length(v) < 2 or q like lower(v) || '%')
        group by q order by count(*) desc, max(created_at) desc limit 6) t), '[]'::jsonb)
  ) into r;
  return r;
end $$;
revoke all on function public.search_suggestions_v88(text) from public;
grant execute on function public.search_suggestions_v88(text) to anon, authenticated;

-- ===== 3. TABLEAU DE BORD BOUTIQUE PRO =====
create or replace function public.shop_dashboard_v88(p_shop uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r jsonb;
begin
  if auth.uid() is null or not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  select jsonb_build_object(
    'orders_30d', (select count(*) from public.orders o where o.shop_id = p_shop and o.created_at > now() - interval '30 days' and o.status not in ('PENDING_PAYMENT','CANCELLED')),
    'revenue_30d', coalesce((select jsonb_object_agg(cur, tot) from (select o.currency cur, sum(o.seller_net_minor) tot from public.orders o
        where o.shop_id = p_shop and o.created_at > now() - interval '30 days' and o.status in ('DELIVERED','COMPLETED') group by o.currency) x), '{}'::jsonb),
    'pending_orders', (select count(*) from public.orders o where o.shop_id = p_shop and o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT')),
    'low_stock', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'stock', p.stock)) from (
        select id, name, stock from public.products where shop_id = p_shop and status = 'published' and stock <= 3 order by stock, name limit 8) p), '[]'::jsonb),
    'top_products', coalesce((select jsonb_agg(jsonb_build_object('name', t.name, 'qty', t.q)) from (
        select oi.name, sum(oi.qty) q from public.order_items oi join public.orders o on o.id = oi.order_id
        where o.shop_id = p_shop and o.created_at > now() - interval '30 days' and o.status not in ('PENDING_PAYMENT','CANCELLED')
        group by oi.name order by sum(oi.qty) desc limit 5) t), '[]'::jsonb),
    'published_products', (select count(*) from public.products where shop_id = p_shop and status = 'published')
  ) into r;
  return r;
end $$;
revoke all on function public.shop_dashboard_v88(uuid) from public, anon;
grant execute on function public.shop_dashboard_v88(uuid) to authenticated;
