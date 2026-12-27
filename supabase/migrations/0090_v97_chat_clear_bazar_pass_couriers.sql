-- HAITIKET V97 — à appliquer APRÈS 0089. Idempotent.
-- 1. Messagerie : retirer une discussion efface aussi son historique pour vous (il ne revient pas si un nouveau message arrive).
-- 2. Bazar fermé puis rouvert : le forfait payé est annulé à la fermeture ; il faut payer à nouveau.
-- 3. Livreurs : plus de blocage par la position GPS ni par la distance ; tout livreur approuvé voit et reçoit les missions ouvertes,
--    y compris un nouveau livreur (alerte des missions déjà ouvertes à son approbation ou à sa mise en disponibilité).
-- 4. Livreur : numéro d'appel et numéro WhatsApp distincts.

-- ===== 1. MESSAGERIE =====
create or replace function public.hidden_message_ids_v67(p_conv uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.is_member(p_conv) then raise exception 'Accès refusé à cette conversation'; end if;
  return coalesce((
    select jsonb_agg(x.id) from (
      select h.message_id as id from public.hidden_messages_v67 h join public.messages m on m.id = h.message_id
        where h.user_id = auth.uid() and m.conversation_id = p_conv
      union
      select m.id from public.messages m join public.conversation_user_state s on s.conversation_id = m.conversation_id and s.user_id = auth.uid()
        where m.conversation_id = p_conv and s.hidden_at is not null and m.created_at <= s.hidden_at
    ) x), '[]'::jsonb);
end $$;

-- ===== 2. BAZAR : FORFAIT ANNULÉ À LA FERMETURE =====
create or replace function public._trg_bazar_close_resets_pass_v97() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'personal' and not coalesce(new.is_official, false)
     and ((new.status = 'closed' and old.status is distinct from 'closed') or (old.status = 'closed' and new.status = 'active')) then
    delete from public.bazar_passes where user_id = new.owner_id and not public._is_official_owner_v90(new.owner_id);
  end if;
  return new;
end $$;
drop trigger if exists shops_bazar_close_resets_pass_v97 on public.shops;
create trigger shops_bazar_close_resets_pass_v97 after update of status on public.shops
  for each row execute function public._trg_bazar_close_resets_pass_v97();

-- ===== 3. LIVREURS : ALERTES ET MISSIONS =====
create or replace function public.list_open_jobs_v80()
returns table(id uuid, order_id uuid, pickup_area text, pay_minor bigint, currency text, created_at timestamptz,
              delivery_kind text, delivery_speed text, promised_minutes integer, items_count bigint, items_preview text, distance_km numeric, shop_name text,
              weight_class text, is_attached boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_lat double precision; v_lng double precision; v_updated timestamptz;
begin
  if v_uid is null then raise exception 'Connexion requise'; end if;
  if not public._is_approved_courier() then raise exception 'Candidature non approuvée'; end if;
  -- La position GPS n'est plus obligatoire : tout livreur approuvé voit les missions ouvertes (la distance est indiquée si elle est connue).
  select cs.lat, cs.lng, cs.location_updated_at into v_lat, v_lng, v_updated from public.courier_status cs where cs.user_id = v_uid;
  if v_updated is null or v_updated < now() - public._gps_max_age() then v_lat := null; v_lng := null; end if;
  return query
  select j.id, j.order_id, j.pickup_area, j.pay_minor, j.currency, j.created_at,
         o.delivery_kind, o.delivery_speed, o.promised_minutes,
         (select count(*) from public.order_items i where i.order_id = o.id),
         (select string_agg(i.qty || '× ' || i.name, ', ') from public.order_items i where i.order_id = o.id),
         case when s.lat is null or s.lng is null or v_lat is null or v_lng is null then null else round(public._km(s.lat, s.lng, v_lat, v_lng)::numeric, 1) end,
         s.name,
         (select case max(case p.weight_class when 'very_heavy' then 4 when 'heavy' then 3 when 'medium' then 2 else 1 end) when 4 then 'very_heavy' when 3 then 'heavy' when 2 then 'medium' else 'light' end
            from public.order_items i join public.products p on p.id = i.product_id where i.order_id = o.id),
         exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id))
  from public.delivery_jobs j
  join public.orders o on o.id = j.order_id
  join public.shops s on s.id = o.shop_id
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and s.status = 'active'
    and not exists (select 1 from public.delivery_job_declines d where d.job_id = j.id and d.courier_id = v_uid)
    and (s.courier_mode = 'open'
         or exists (select 1 from public.attached_couriers a where a.courier_id = v_uid and (a.owner_shop = s.id or a.owner_user = o.customer_id))
         or (s.courier_mode = 'attached_first' and j.created_at < now() - interval '10 minutes'))
  order by (o.delivery_speed = 'immediate') desc, j.created_at desc limit 50;
end $$;
revoke all on function public.list_open_jobs_v80() from public, anon;
grant execute on function public.list_open_jobs_v80() to authenticated;

create or replace function public._trg_new_job() returns trigger language plpgsql security definer set search_path = public as $$
declare v_mode text; v_shop uuid; v_cust uuid; v_speed text; v_title text; v_body text;
begin
  select s.courier_mode, s.id, o.customer_id, o.delivery_speed into v_mode, v_shop, v_cust, v_speed
  from public.orders o join public.shops s on s.id = o.shop_id where o.id = new.order_id;
  v_title := case when v_speed = 'immediate' then '⚡ Mission IMMÉDIATE : colis prêt' else 'Colis prêt : proposez votre prix' end;
  v_body := 'Un colis est prêt à être collecté chez ' || coalesce(new.pickup_area, 'la boutique') || '. Proposez votre prix et votre délai.';
  -- Tous les livreurs approuvés (disponibles, ou qui n'ont jamais réglé leur disponibilité), où qu'ils soient.
  insert into public.notifications(user_id, kind, title, body, ref)
  select a.user_id, 'job', v_title, v_body, new.id
  from (select distinct user_id from public.courier_applications where status = 'approved') a
  left join public.courier_status cs on cs.user_id = a.user_id
  where coalesce(cs.available, true)
    and (coalesce(v_mode, 'open') = 'open'
         or exists (select 1 from public.attached_couriers ac where ac.courier_id = a.user_id and (ac.owner_shop = v_shop or ac.owner_user = v_cust)))
  limit 500;
  return new;
end $$;

-- Un livreur qui vient d'être approuvé, ou qui se remet « disponible », est alerté des missions déjà ouvertes.
create or replace function public._notify_open_jobs_for_v97(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications(user_id, kind, title, body, ref)
  select p_user, 'job', 'Mission disponible : proposez votre prix', 'Un colis attend un livreur chez ' || coalesce(j.pickup_area, 'la boutique') || '.', j.id
  from public.delivery_jobs j join public.orders o on o.id = j.order_id
  where j.status = 'open' and o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP'
    and not exists (select 1 from public.notifications n where n.user_id = p_user and n.kind = 'job' and n.ref = j.id)
  order by j.created_at desc limit 10;
end $$;
revoke all on function public._notify_open_jobs_for_v97(uuid) from public, anon, authenticated;

create or replace function public._trg_courier_approved_v97() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'approved' and old.status is distinct from 'approved' then
    begin perform public._notify_open_jobs_for_v97(new.user_id); exception when others then null; end;
  end if;
  return new;
end $$;
drop trigger if exists courier_applications_open_jobs_v97 on public.courier_applications;
create trigger courier_applications_open_jobs_v97 after update of status on public.courier_applications
  for each row execute function public._trg_courier_approved_v97();

create or replace function public._trg_courier_available_v97() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.available and (tg_op = 'INSERT' or old.available is distinct from true) then
    begin perform public._notify_open_jobs_for_v97(new.user_id); exception when others then null; end;
  end if;
  return new;
end $$;
drop trigger if exists courier_status_open_jobs_v97 on public.courier_status;
create trigger courier_status_open_jobs_v97 after insert or update of available on public.courier_status
  for each row execute function public._trg_courier_available_v97();

-- ===== 4. LIVREUR : NUMÉROS DISTINCTS =====
alter table public.courier_applications add column if not exists call_phone text;
alter table public.courier_applications add column if not exists whatsapp_phone text;

create or replace function public.update_my_courier_numbers_v97(p_call text, p_whatsapp text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_call text := nullif(regexp_replace(coalesce(p_call, ''), '[^0-9+]', '', 'g'), ''); v_wa text := nullif(regexp_replace(coalesce(p_whatsapp, ''), '[^0-9+]', '', 'g'), ''); n int;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if v_call is not null and char_length(v_call) not between 8 and 16 then raise exception 'Numéro d’appel invalide (8 à 16 chiffres)'; end if;
  if v_wa is not null and char_length(v_wa) not between 8 and 16 then raise exception 'Numéro WhatsApp invalide (8 à 16 chiffres)'; end if;
  update public.courier_applications set call_phone = v_call, whatsapp_phone = v_wa where user_id = auth.uid() and status = 'approved';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Seul un livreur approuvé peut régler ses numéros'; end if;
  return jsonb_build_object('call', v_call, 'whatsapp', v_wa);
end $$;
revoke all on function public.update_my_courier_numbers_v97(text, text) from public, anon;
grant execute on function public.update_my_courier_numbers_v97(text, text) to authenticated;

create or replace function public.order_contacts(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid(); o public.orders; s public.shops; j public.delivery_jobs;
  res jsonb := '[]'::jsonb; is_cust boolean; is_seller boolean; is_courier boolean;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Commande introuvable'; end if;
  select * into s from public.shops where id = o.shop_id;
  select * into j from public.delivery_jobs where order_id = o.id and courier_id is not null;
  is_cust := o.customer_id = uid;
  is_seller := s.owner_id = uid;
  is_courier := j.courier_id is not null and j.courier_id = uid;
  if not (is_cust or is_seller or is_courier) then raise exception 'Accès refusé'; end if;
  if o.status in ('PENDING_PAYMENT','PAYMENT_PROCESSING','CANCELLED') then
    return res;
  end if;

  if not is_cust then
    res := res || coalesce((select jsonb_build_array(jsonb_build_object(
      'role','client',
      'name', coalesce(p.display_name,'Client'),
      'phone', p.phone,
      'whatsapp', coalesce(nullif(p.whatsapp,''), p.phone))) from public.profiles p where p.id = o.customer_id), '[]'::jsonb);
  end if;
  if not is_seller then
    res := res || coalesce((select jsonb_build_array(jsonb_build_object(
      'role','vendeur',
      'name', coalesce(s.name, p.display_name, 'Vendeur'),
      'phone', p.phone,
      'whatsapp', coalesce(nullif(p.whatsapp,''), p.phone))) from public.profiles p where p.id = s.owner_id), '[]'::jsonb);
  end if;
  if j.courier_id is not null and not is_courier then
    res := res || coalesce((select jsonb_build_array(jsonb_build_object(
      'role','livreur',
      'name', coalesce(p.display_name, ca.full_name, 'Livreur HAITIKET'),
      'phone', case when coalesce(ca.share_call, true) then coalesce(nullif(ca.call_phone,''), nullif(p.phone,''), ca.phone) end,
      'whatsapp', case when coalesce(ca.share_whatsapp, true) then coalesce(nullif(ca.whatsapp_phone,''), nullif(p.whatsapp,''), nullif(p.phone,''), ca.phone) end))
      from (select 1) x
      left join public.profiles p on p.id = j.courier_id
      left join lateral (select c.full_name, c.phone, c.share_call, c.share_whatsapp, c.call_phone, c.whatsapp_phone from public.courier_applications c where c.user_id = j.courier_id order by c.created_at desc limit 1) ca on true), '[]'::jsonb);
  end if;
  return res;
end $$;
revoke all on function public.order_contacts(uuid) from public, anon;
grant execute on function public.order_contacts(uuid) to authenticated;

-- ===== 5. PROPOSER SON PRIX / CHOISIR UNE OFFRE : SANS EXIGENCE DE POSITION GPS =====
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

  -- La position GPS n'est plus exigée : tout livreur approuvé peut proposer son prix.
  select lat,lng,location_updated_at into v_lat,v_lng,v_updated from public.courier_status where user_id=v_uid;
  select s.lat,s.lng into v_shop_lat,v_shop_lng
  from public.orders o join public.shops s on s.id=o.shop_id
  where o.id=v_job.order_id and o.delivery_mode='delivery'
    and o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') and s.status='active';
  if not found then raise exception 'Commande non éligible à une offre de livraison'; end if;
  v_distance := case when v_shop_lat is null or v_shop_lng is null or v_lat is null or v_lng is null or v_updated is null or v_updated < now()-public._gps_max_age() then 0 else public._km(v_shop_lat, v_shop_lng, v_lat, v_lng) end;

  select greatest(1, least(60, coalesce(value::integer, 10))) into v_expiry
  from public.platform_settings where key = 'delivery_offer_expiry_minutes';
  v_expiry := coalesce(v_expiry, 10);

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
  if exists(select 1 from public.courier_status cs where cs.user_id=f.courier_id and cs.available=false) then
    raise exception 'Le coursier n’est plus disponible : choisissez une autre offre';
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
