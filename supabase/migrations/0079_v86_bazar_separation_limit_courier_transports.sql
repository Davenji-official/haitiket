-- HAITIKET V86 — à appliquer APRÈS 0078. Idempotent.
-- 1. Les annonces Bazar (boutique personnelle) n'apparaissent JAMAIS dans l'espace livreur et ne déclenchent aucune alerte livreur.
-- 2. Maximum 10 annonces Bazar par personne (réglable : bazar_max_listings).
-- 3. Espace Bazar : nom demandé à chaque (re)création ; un Bazar fermé se recrée avec un nouveau nom.
-- 4. Livreur approuvé : peut modifier / ajouter ses moyens de transport sans refaire de candidature.

-- ===== 1. LIVREURS =====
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
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and s.status = 'active' and coalesce(s.kind,'pro') <> 'personal'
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
  if exists (select 1 from public.orders o2 join public.shops s2 on s2.id = o2.shop_id where o2.id = new.order_id and s2.kind = 'personal') then return new; end if; -- Bazar : aucune alerte livreur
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

-- ===== 2. PLAFOND BAZAR =====
insert into public.platform_settings(key, value) values ('bazar_max_listings', '10') on conflict (key) do nothing;

create or replace function public._guard_bazar_limit_v86() returns trigger language plpgsql security definer set search_path = public as $$
declare v_owner uuid; v_kind text; v_n int; v_max int;
begin
  if new.source <> 'bazar' then return new; end if;
  select owner_id, kind into v_owner, v_kind from public.shops where id = new.shop_id;
  if v_owner is null or coalesce(v_kind, 'pro') <> 'personal' then return new; end if;
  begin v_max := coalesce(nullif((select value from public.platform_settings where key = 'bazar_max_listings'), '')::int, 10); exception when others then v_max := 10; end;
  select count(*) into v_n from public.products p join public.shops s on s.id = p.shop_id
   where s.owner_id = v_owner and s.kind = 'personal' and p.source = 'bazar' and p.status not in ('removed','blocked');
  if v_n >= v_max then raise exception 'bazar_limit_reached'; end if;
  return new;
end $$;
drop trigger if exists products_bazar_limit_v86 on public.products;
create trigger products_bazar_limit_v86 before insert on public.products for each row execute function public._guard_bazar_limit_v86();

-- ===== 3. ESPACE BAZAR : NOM DEMANDÉ =====
create or replace function public.ensure_personal_shop_v86(p_city text, p_name text) returns uuid
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); sid uuid; st text; v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  select id, status into sid, st from public.shops where owner_id = uid and kind = 'personal' order by (status = 'active') desc, created_at desc limit 1;
  if sid is not null and st = 'active' then return sid; end if;
  if sid is not null and st not in ('closed','pending','paused','inactive','archived') then raise exception 'Votre espace Bazar est suspendu : contactez le support.'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then raise exception 'Donnez un nom à votre Bazar (2 à 80 caractères).'; end if;
  if exists (select 1 from public.shops s where s.status <> 'closed' and s.id is distinct from sid and public._name_norm(s.name) = public._name_norm(v_name)) then
    raise exception 'Ce nom est déjà pris : chaque boutique et chaque Bazar doit avoir un nom unique.';
  end if;
  if sid is not null then
    update public.shops set status = 'active', name = v_name, city = coalesce(nullif(trim(p_city), ''), city) where id = sid;
    return sid;
  end if;
  insert into public.shops(owner_id, name, city, status, kind) values (uid, v_name, nullif(trim(p_city), ''), 'active', 'personal') returning id into sid;
  return sid;
end $$;
revoke all on function public.ensure_personal_shop_v86(text, text) from public, anon;
grant execute on function public.ensure_personal_shop_v86(text, text) to authenticated;

-- Les boutiques personnelles ne portent jamais le badge « vérifiée ».
update public.shops set verified_at = null where kind = 'personal' and verified_at is not null;

-- ===== 4. MOYENS DE TRANSPORT DU LIVREUR =====
alter table public.courier_applications add column if not exists transports text[];

create or replace function public.update_my_courier_transports_v86(p_transports text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v text[]; n int;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  select coalesce(array_agg(distinct t), '{}') into v from unnest(coalesce(p_transports, '{}')) t where t in ('pied','velo','moto','voiture','camionnette');
  if coalesce(array_length(v, 1), 0) = 0 then raise exception 'Choisissez au moins un moyen de transport'; end if;
  update public.courier_applications set transports = v, transport = v[1]
   where user_id = auth.uid() and status = 'approved';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Seul un livreur approuvé peut modifier ses moyens de transport'; end if;
  return jsonb_build_object('transports', to_jsonb(v));
end $$;
revoke all on function public.update_my_courier_transports_v86(text[]) from public, anon;
grant execute on function public.update_my_courier_transports_v86(text[]) to authenticated;
