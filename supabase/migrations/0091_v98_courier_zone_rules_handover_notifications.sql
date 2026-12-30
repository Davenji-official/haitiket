-- HAITIKET V98 — à appliquer APRÈS 0090. Idempotent.
-- Règle des missions (corrige la 0090) : un livreur voit et reçoit les missions SEULEMENT s'il est disponible, avec une position GPS de moins de
-- 20 minutes et à moins de 30 km de la boutique. Il peut actualiser sa zone avec « Trouver les missions dans ma zone ».
-- + une seule offre en attente par livreur, nettoyage des missions déjà attribuées, remise en circulation quand un livreur se désiste,
--   rappels au client pour choisir une offre, confirmations de collecte / de remise aux DEUX côtés.

insert into public.platform_settings(key, value) values ('courier_gps_max_minutes', '20'), ('courier_alert_radius_km', '30')
on conflict (key) do update set value = excluded.value;

create or replace function public._courier_radius_km() returns double precision
language sql stable security definer set search_path = public as $$
  select coalesce((select nullif(value, '')::double precision from public.platform_settings where key = 'courier_alert_radius_km'), 30.0) $$;
revoke all on function public._courier_radius_km() from public, anon, authenticated;

-- ===== Liste des missions =====
drop function if exists public.list_open_jobs_v80();
create or replace function public.list_open_jobs_v80()
returns table(id uuid, order_id uuid, pickup_area text, pay_minor bigint, currency text, created_at timestamptz,
              delivery_kind text, delivery_speed text, promised_minutes integer, items_count bigint, items_preview text, distance_km numeric, shop_name text,
              weight_class text, is_attached boolean, my_offer_minor bigint)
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
         exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id)),
         (select jo.amount_minor from public.delivery_job_offers jo where jo.job_id = j.id and jo.courier_id = v_uid and jo.status = 'pending' and jo.expires_at > now())
  from public.delivery_jobs j
  join public.orders o on o.id = j.order_id
  join public.shops s on s.id = o.shop_id
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and s.status = 'active'
    and (s.lat is null or s.lng is null or public._km(s.lat, s.lng, v_lat, v_lng) <= public._courier_radius_km())
    and not exists (select 1 from public.delivery_job_declines d where d.job_id = j.id and d.courier_id = v_uid)
    and (s.courier_mode = 'open'
         or exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id))
         or (s.courier_mode = 'attached_first' and j.created_at < now() - interval '10 minutes'))
  order by (o.delivery_speed = 'immediate') desc, j.created_at desc limit 50;
end $$;
revoke all on function public.list_open_jobs_v80() from public, anon;
grant execute on function public.list_open_jobs_v80() to authenticated;

-- ===== Alertes : livreurs disponibles, position récente, dans la zone =====
create or replace function public._alert_couriers_for_job_v98(p_job uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare v_lat double precision; v_lng double precision; v_radius double precision := public._courier_radius_km(); v_n integer := 0;
        v_speed text; v_mode text; v_shop uuid; v_cust uuid; v_title text; v_body text; v_area text;
begin
  select s.lat, s.lng, o.delivery_speed, s.courier_mode, s.id, o.customer_id, j.pickup_area into v_lat, v_lng, v_speed, v_mode, v_shop, v_cust, v_area
  from public.delivery_jobs j join public.orders o on o.id = j.order_id join public.shops s on s.id = o.shop_id where j.id = p_job;
  v_title := case when v_speed = 'immediate' then '⚡ Mission IMMÉDIATE dans votre zone' else 'Mission dans votre zone : proposez votre prix' end;
  v_body := 'Un colis est prêt à être collecté chez ' || coalesce(v_area, 'la boutique') || '. Proposez votre prix et votre délai.';
  insert into public.notifications(user_id, kind, title, body, ref)
  select cs.user_id, 'job', v_title, v_body, p_job
  from public.courier_status cs
  where cs.available and cs.lat is not null and cs.location_updated_at > now() - public._gps_max_age()
    and exists (select 1 from public.courier_applications a where a.user_id = cs.user_id and a.status = 'approved')
    and (coalesce(v_mode, 'open') = 'open' or exists (select 1 from public.attached_couriers ac where ac.courier_id = cs.user_id and (ac.owner_shop = v_shop or ac.owner_user = v_cust)))
    and (v_lat is null or v_lng is null or public._km(v_lat, v_lng, cs.lat, cs.lng) <= v_radius);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public._alert_couriers_for_job_v98(uuid) from public, anon, authenticated;

create or replace function public._trg_new_job() returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._alert_couriers_for_job_v98(new.id);
  return new;
end $$;

-- Un livreur qui entre dans une zone (nouvelle position) ou devient disponible reçoit les missions ouvertes de cette zone.
create or replace function public._notify_open_jobs_for_v97(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
declare cs public.courier_status; v_radius double precision := public._courier_radius_km();
begin
  select * into cs from public.courier_status where user_id = p_user;
  if cs.user_id is null or not cs.available or cs.lat is null or cs.location_updated_at is null or cs.location_updated_at < now() - public._gps_max_age() then return; end if;
  if not exists (select 1 from public.courier_applications a where a.user_id = p_user and a.status = 'approved') then return; end if;
  insert into public.notifications(user_id, kind, title, body, ref)
  select p_user, 'job', 'Mission disponible dans votre zone', 'Un colis attend un livreur chez ' || coalesce(j.pickup_area, 'la boutique') || '. Proposez votre prix.', j.id
  from public.delivery_jobs j join public.orders o on o.id = j.order_id join public.shops s on s.id = o.shop_id
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and s.status = 'active'
    and (s.lat is null or s.lng is null or public._km(s.lat, s.lng, cs.lat, cs.lng) <= v_radius)
    and (s.courier_mode = 'open' or exists (select 1 from public.attached_couriers ac where ac.courier_id = p_user and (ac.owner_shop = s.id or ac.owner_user = o.customer_id)))
    and not exists (select 1 from public.delivery_job_declines d where d.job_id = j.id and d.courier_id = p_user)
    and not exists (select 1 from public.notifications n where n.user_id = p_user and n.kind = 'job' and n.ref = j.id)
  order by j.created_at desc limit 10;
end $$;
revoke all on function public._notify_open_jobs_for_v97(uuid) from public, anon, authenticated;

create or replace function public._trg_courier_available_v97() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.available and new.lat is not null and (tg_op = 'INSERT' or old.available is distinct from new.available or old.lat is distinct from new.lat or old.lng is distinct from new.lng) then
    begin perform public._notify_open_jobs_for_v97(new.user_id); exception when others then null; end;
  end if;
  return new;
end $$;
drop trigger if exists courier_status_open_jobs_v97 on public.courier_status;
create trigger courier_status_open_jobs_v97 after insert or update of available, lat, lng on public.courier_status
  for each row execute function public._trg_courier_available_v97();

-- ===== Statut d'une mission : nettoyage, remise en circulation, confirmations des deux côtés =====
alter table public.delivery_jobs add column if not exists offers_reminded_at timestamptz;
alter table public.delivery_jobs add column if not exists offers_reminders integer not null default 0;

create or replace function public._trg_job_status_v98() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_cust uuid; v_owner uuid; v_shop_name text;
begin
  select o.customer_id, s.owner_id, s.name into v_cust, v_owner, v_shop_name from public.orders o join public.shops s on s.id = o.shop_id where o.id = new.order_id;
  if old.status = 'open' and new.status = 'assigned' then
    -- la mission n'est plus disponible pour les autres livreurs
    delete from public.notifications where kind = 'job' and ref = new.id and user_id is distinct from new.courier_id;
  elsif old.status is distinct from 'open' and new.status = 'open' then
    -- le livreur s'est désisté : toutes les anciennes offres tombent, la mission redevient disponible pour tous
    update public.delivery_job_offers set status = 'expired', updated_at = now() where job_id = new.id and status <> 'expired' and status <> 'withdrawn';
    delete from public.notifications where kind = 'job' and ref = new.id;
    begin perform public._alert_couriers_for_job_v98(new.id); exception when others then null; end;
    begin insert into public.notifications(user_id, kind, title, body, ref) values (v_cust, 'offer', 'Livreur désisté : choisissez un autre livreur', 'Le livreur ne peut plus effectuer la livraison. Les livreurs de la zone sont de nouveau alertés et pourront proposer leur prix.', new.order_id); exception when others then null; end;
  elsif old.status is distinct from 'picked_up' and new.status = 'picked_up' then
    begin
      insert into public.notifications(user_id, kind, title, body, ref) values
        (v_owner, 'handover', '✅ Collecte confirmée', 'Le livreur a collecté le colis. Il est en route vers le client.', new.order_id),
        (v_cust, 'handover', '✅ Colis collecté', 'Votre colis vient d''être collecté par le livreur : il arrive.', new.order_id);
    exception when others then null; end;
  elsif old.status is distinct from 'delivered' and new.status = 'delivered' then
    begin
      insert into public.notifications(user_id, kind, title, body, ref) values
        (v_owner, 'handover', '✅ Livraison confirmée', 'Le client a reçu son colis. Le paiement est libéré.', new.order_id),
        (v_cust, 'handover', '✅ Livraison confirmée', 'Vous avez bien reçu votre colis. Merci !', new.order_id);
      if new.courier_id is not null then
        insert into public.notifications(user_id, kind, title, body, ref) values (new.courier_id, 'handover', '✅ Remise confirmée', 'Livraison terminée : votre rémunération est libérée.', new.order_id);
      end if;
    exception when others then null; end;
  end if;
  return new;
end $$;
drop trigger if exists delivery_jobs_status_v98 on public.delivery_jobs;
create trigger delivery_jobs_status_v98 after update of status on public.delivery_jobs for each row execute function public._trg_job_status_v98();

-- ===== Rappels au client : choisissez une offre =====
create or replace function public.process_offer_reminders_v98() returns integer
language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0;
begin
  for r in
    select j.id as job_id, o.id as order_id, o.customer_id
    from public.delivery_jobs j join public.orders o on o.id = j.order_id
    where j.status = 'open' and o.status = 'READY_FOR_PICKUP' and j.offers_reminders < 4
      and exists (select 1 from public.delivery_job_offers x where x.job_id = j.id and x.status = 'pending' and x.expires_at > now() and x.created_at < now() - interval '2 minutes')
      and (j.offers_reminded_at is null or j.offers_reminded_at < now() - interval '4 minutes')
  loop
    begin
      insert into public.notifications(user_id, kind, title, body, ref)
      values (r.customer_id, 'offer', '⏳ Choisissez votre livreur', 'Des livreurs attendent votre réponse. Choisissez une offre pour lancer la livraison.', r.order_id);
      update public.delivery_jobs set offers_reminded_at = now(), offers_reminders = offers_reminders + 1 where id = r.job_id;
      n := n + 1;
    exception when others then null; end;
  end loop;
  return n;
end $$;
revoke all on function public.process_offer_reminders_v98() from public, anon, authenticated;
do $$ begin perform cron.unschedule('haitiket-offer-reminders-v98'); exception when others then null; end $$;
do $$ begin perform cron.schedule('haitiket-offer-reminders-v98', '*/2 * * * *', 'select public.process_offer_reminders_v98()');
exception when others then raise notice 'pg_cron indisponible : les rappels de choix de livreur ne partiront pas.'; end $$;

-- ===== Proposer son prix (1 seule offre en attente) / choisir une offre =====
create or replace function public.propose_delivery_price(
  p_job uuid, p_amount_minor bigint, p_currency text, p_eta_minutes integer, p_note text default null
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_job public.delivery_jobs; v_lat double precision; v_lng double precision;
  v_updated timestamptz; v_shop_lat double precision; v_shop_lng double precision;
  v_distance double precision; v_id uuid; v_expiry integer := 10;
begin
  if v_uid is null then raise exception 'Connexion requise'; end if;
  if not public._is_approved_courier() then raise exception 'Coursier non approuvé'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'Prix de livraison invalide'; end if;
  if p_currency not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  if p_eta_minutes is null or p_eta_minutes < 1 or p_eta_minutes > 1440 then raise exception 'Délai estimé invalide'; end if;
  if length(coalesce(p_note,'')) > 500 then raise exception 'Note trop longue'; end if;

  select * into v_job from public.delivery_jobs where id=p_job for update;
  if v_job.id is null or v_job.status <> 'open' then raise exception 'Mission non disponible'; end if;
  if v_job.currency <> p_currency then raise exception 'La devise doit correspondre à celle de la mission'; end if;

  select lat,lng,location_updated_at into v_lat,v_lng,v_updated
  from public.courier_status where user_id=v_uid and available=true;
  if v_lat is null or v_lng is null or v_updated is null or v_updated < now()-public._gps_max_age() then
    raise exception 'Position GPS absente ou trop ancienne';
  end if;
  select s.lat,s.lng into v_shop_lat,v_shop_lng
  from public.orders o join public.shops s on s.id=o.shop_id
  where o.id=v_job.order_id and o.delivery_mode='delivery'
    and o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') and s.status='active';
  if not found then raise exception 'Commande non éligible à une offre de livraison'; end if;
  v_distance := case when v_shop_lat is null or v_shop_lng is null then 0 else public._km(v_shop_lat, v_shop_lng, v_lat, v_lng) end;
  if v_distance > public._courier_radius_km() then raise exception 'Mission hors de votre zone (rayon autorisé : % km)', public._courier_radius_km(); end if;

  select greatest(1, least(60, coalesce(value::integer, 10))) into v_expiry
  from public.platform_settings where key = 'delivery_offer_expiry_minutes';
  v_expiry := coalesce(v_expiry, 10);

  if exists (select 1 from public.delivery_job_offers where job_id = p_job and courier_id = v_uid and status = 'pending' and expires_at > now()) then
    raise exception 'Vous avez déjà proposé votre prix pour cette mission : attendez la réponse du client.';
  end if;
  insert into public.delivery_job_offers(job_id,courier_id,amount_minor,currency,eta_minutes,note,status,expires_at,updated_at)
  values(p_job,v_uid,p_amount_minor,p_currency,p_eta_minutes,nullif(trim(coalesce(p_note,'')),''),'pending',now()+make_interval(mins => v_expiry),now())
  on conflict(job_id,courier_id) do update set
    amount_minor=excluded.amount_minor, currency=excluded.currency, eta_minutes=excluded.eta_minutes,
    note=excluded.note, status='pending', expires_at=excluded.expires_at, updated_at=now()
  where public.delivery_job_offers.status in ('pending','expired','withdrawn')
  returning id into v_id;
  if v_id is null then raise exception 'Une offre a déjà été sélectionnée ou cette offre ne peut plus être modifiée'; end if;
  return v_id;
end $$;
revoke all on function public.propose_delivery_price(uuid,bigint,text,integer,text) from public, anon;
grant execute on function public.propose_delivery_price(uuid,bigint,text,integer,text) to authenticated;

create or replace function public.select_delivery_price_offer(p_offer uuid) returns void
language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); f public.delivery_job_offers; j public.delivery_jobs; o public.orders; aid uuid; bal bigint; delta bigint; ref text;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  select * into f from public.delivery_job_offers where id=p_offer for update;
  if f.id is null then raise exception 'Offre introuvable'; end if;
  select * into j from public.delivery_jobs where id=f.job_id for update;
  if j.id is null or j.status<>'open' then raise exception 'La mission a déjà été attribuée ou fermée'; end if;
  select * into o from public.orders where id=j.order_id and customer_id=uid and delivery_mode='delivery' for update;
  if o.id is null then raise exception 'Seul le client de la commande peut choisir le prix'; end if;
  if o.status not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then raise exception 'Commande non éligible à la sélection d’un coursier'; end if;
  if f.status<>'pending' or f.expires_at<=now() then raise exception 'Cette offre a expiré'; end if;
  if f.currency<>o.currency or j.currency<>o.currency then raise exception 'La devise de l’offre ne correspond pas à la commande'; end if;
  if not exists(select 1 from public.courier_status cs where cs.user_id=f.courier_id and cs.available=true and cs.location_updated_at>now()-public._gps_max_age()) then
    raise exception 'Le coursier n’est plus disponible ou sa position est trop ancienne';
  end if;
  delta:=f.amount_minor-o.delivery_minor;
  if delta<>0 then perform public._adjust_order_payment(o.id, delta, 'delivery_offer', f.id); end if;
  update public.orders set delivery_minor=f.amount_minor,total_minor=total_minor+delta where id=o.id;
  update public.delivery_jobs set status='assigned',courier_id=f.courier_id,assigned_at=now(),pay_minor=f.amount_minor,currency=f.currency where id=j.id and status='open';
  if not found then raise exception 'La mission a été attribuée simultanément à un autre coursier'; end if;
  update public.delivery_job_offers set status='selected',updated_at=now() where id=f.id;
  update public.delivery_job_offers set status='rejected',updated_at=now() where job_id=j.id and id<>f.id and status='pending';
end $$;
revoke all on function public.select_delivery_price_offer(uuid) from public, anon;
grant execute on function public.select_delivery_price_offer(uuid) to authenticated;
