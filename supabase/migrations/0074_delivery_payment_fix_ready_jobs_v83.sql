-- HAITIKET V83 — CORRECTIF CRITIQUE de la collecte (paiement de commande), mission ouverte quand le colis est PRÊT,
-- livreur qui abandonne = mission revisible, codes par rôle, notifications supprimables, catégories de poids, délais jusqu'à 12 mois,
-- transferts entre utilisateurs, livreurs attitrés, obstacles routiers signalés. À appliquer APRÈS 0073. Idempotent.

-- 1. CORRECTIF : le prix de livraison choisi doit rester DANS le paiement de la commande
-- (la collecte, les remboursements et les litiges comparent l'écriture « ORDER: » au total de la commande ;
--  l'ancienne écriture séparée du prix de livraison bloquait la collecte : « Paiement vérifié introuvable »).
create or replace function public._adjust_order_payment(p_order uuid, p_delta bigint, p_reason text, p_ref uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t public.wallet_transactions; bal bigint;
begin
  if p_delta = 0 then return; end if;
  select * into t from public.wallet_transactions where reference = 'ORDER:' || p_order::text and kind = 'purchase' and status = 'successful' for update;
  if t.id is null then raise exception 'Paiement de la commande introuvable : ajustement impossible'; end if;
  if p_delta > 0 then
    bal := public._wallet_balance_minor(t.account_id);
    if bal < p_delta then raise exception 'Solde insuffisant pour ajouter % au paiement (solde : %)', (p_delta / 100.0)::numeric(14,2), (bal / 100.0)::numeric(14,2); end if;
  end if;
  update public.wallet_transactions set amount_minor = amount_minor + p_delta, updated_at = now(),
    metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object('adjustments',
      coalesce(metadata->'adjustments', '[]'::jsonb) || jsonb_build_array(jsonb_build_object('at', now(), 'delta', p_delta, 'reason', p_reason, 'ref', p_ref)))
  where id = t.id;
end $$;
revoke all on function public._adjust_order_payment(uuid,bigint,text,uuid) from public, anon, authenticated;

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

-- Rattrapage des commandes déjà ajustées avec l'ancienne méthode (écritures DELIVERY_OFFER / DELIVERY_REFUND / DELIVERY_REASSIGN séparées)
do $$
declare r record; v_net bigint;
begin
  for r in select distinct (regexp_match(t.reference, '^DELIVERY_(?:OFFER|REFUND|REASSIGN):([0-9a-f-]{36})'))[1]::uuid as order_id
           from public.wallet_transactions t where t.reference ~ '^DELIVERY_(OFFER|REFUND|REASSIGN):' and t.status = 'successful' loop
    begin
      select coalesce(sum(case when t.kind = 'purchase' then t.amount_minor else -t.amount_minor end), 0) into v_net
        from public.wallet_transactions t where t.reference ~ ('^DELIVERY_(OFFER|REFUND|REASSIGN):' || r.order_id::text) and t.status = 'successful';
      update public.wallet_transactions set amount_minor = amount_minor + v_net, metadata = coalesce(metadata,'{}'::jsonb) || jsonb_build_object('merged_delivery_net', v_net)
        where reference = 'ORDER:' || r.order_id::text and kind = 'purchase' and status = 'successful';
      if found then
        update public.wallet_transactions set status = 'reversed', metadata = coalesce(metadata,'{}'::jsonb) || jsonb_build_object('merged_into_order', r.order_id)
          where reference ~ ('^DELIVERY_(OFFER|REFUND|REASSIGN):' || r.order_id::text) and status = 'successful';
      end if;
    exception when others then raise notice 'fusion % : %', r.order_id, sqlerrm;
    end;
  end loop;
end $$;

-- 2. MISSION OUVERTE QUAND LE COLIS EST PRÊT (cahier §32 : paiement > préparation > attribution du livreur > collecte)
create or replace function public.create_delivery_job(p_order uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_area text; jid uuid;
begin
  select id into jid from public.delivery_jobs where order_id = p_order;
  if jid is not null then return jid; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null or o.delivery_mode <> 'delivery' then return null; end if;
  if o.status <> 'READY_FOR_PICKUP' then return null; end if;
  select s.name || coalesce(' · ' || s.city, '') into v_area from public.shops s where s.id = o.shop_id;
  insert into public.delivery_jobs(order_id, pickup_area, dropoff_address, pay_minor, currency, pickup_pin)
  values (o.id, coalesce(v_area, 'Zone non précisée'), coalesce(nullif(trim(o.delivery_address),''), 'Adresse à préciser avec le client'), o.delivery_minor, o.currency, public._gen_pin())
  on conflict (order_id) do nothing returning id into jid;
  if jid is null then select id into jid from public.delivery_jobs where order_id = p_order; end if;
  return jid;
end $$;
revoke all on function public.create_delivery_job(uuid) from public, anon, authenticated;

drop trigger if exists orders_paid_job on public.orders;
create or replace function public._trg_order_ready_job() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'READY_FOR_PICKUP' and old.status is distinct from 'READY_FOR_PICKUP' then
    update public.order_pins set issued_at = now() where order_id = new.id;
    if new.delivery_mode = 'delivery' then
      begin
        perform public.create_delivery_job(new.id);
      exception when others then
        raise warning 'create_delivery_job a échoué pour la commande % : %', new.id, sqlerrm;
      end;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists orders_ready_job on public.orders;
create trigger orders_ready_job after update of status on public.orders for each row execute function public._trg_order_ready_job();

delete from public.delivery_job_offers where job_id in (
  select j.id from public.delivery_jobs j join public.orders o on o.id = j.order_id
  where j.status = 'open' and o.status in ('PAID','CONFIRMED','PREPARING') and not exists (select 1 from public.delivery_job_offers f where f.job_id = j.id and f.status = 'selected'));
delete from public.delivery_jobs j using public.orders o
  where o.id = j.order_id and j.status = 'open' and o.status in ('PAID','CONFIRMED','PREPARING');
do $$
declare r record;
begin
  for r in select o.id from public.orders o where o.delivery_mode = 'delivery' and o.status = 'READY_FOR_PICKUP' and not exists (select 1 from public.delivery_jobs j where j.order_id = o.id) loop
    begin perform public.create_delivery_job(r.id); exception when others then raise notice 'rattrapage % : %', r.id, sqlerrm; end;
  end loop;
end $$;

create or replace function public._trg_immediate_prealert() returns trigger language plpgsql security definer set search_path = public as $$
declare v_lat double precision; v_lng double precision;
begin
  if new.status = 'PAID' and old.status is distinct from 'PAID' and new.delivery_mode = 'delivery' and new.delivery_speed = 'immediate' then
    select s.lat, s.lng into v_lat, v_lng from public.shops s where s.id = new.shop_id;
    insert into public.notifications(user_id, kind, title, body)
    select cs.user_id, 'info', '⚡ Commande immédiate en préparation', 'La mission de livraison s''ouvrira dès que le colis est prêt : restez disponible avec le GPS actif.'
    from public.courier_status cs
    where cs.available and cs.location_updated_at > now() - public._gps_max_age()
      and exists (select 1 from public.courier_applications a where a.user_id = cs.user_id and a.status = 'approved')
      and (v_lat is null or cs.lat is null or public._km(v_lat, v_lng, cs.lat, cs.lng) <= 15);
  end if;
  return new;
end $$;
drop trigger if exists orders_immediate_prealert on public.orders;
create trigger orders_immediate_prealert after update of status on public.orders for each row execute function public._trg_immediate_prealert();

-- 3. LIVREUR QUI ABANDONNE : la mission redevient visible POUR LUI aussi (il peut re-proposer son prix)
create or replace function public.courier_release_job(p_job uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.delivery_jobs where id = p_job and courier_id = auth.uid()) then raise exception 'Mission introuvable'; end if;
  perform public._reopen_job(p_job, coalesce(nullif(trim(p_reason),''), 'libérée par le livreur'));
  delete from public.delivery_job_declines where job_id = p_job and courier_id = auth.uid();
end $$;
revoke all on function public.courier_release_job(uuid,text) from public, anon;
grant execute on function public.courier_release_job(uuid,text) to authenticated;

create or replace function public._reopen_job(p_job uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = public as $$
declare j public.delivery_jobs; o public.orders; v_paid bigint; v_old uuid;
begin
  select * into j from public.delivery_jobs where id = p_job for update;
  if j.id is null then raise exception 'Mission introuvable'; end if;
  if j.status <> 'assigned' then raise exception 'La mission ne peut être rouverte qu''avant la collecte du colis'; end if;
  select * into o from public.orders where id = j.order_id for update;
  if o.status not in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then raise exception 'Commande non éligible à la réaffectation'; end if;
  v_old := j.courier_id; v_paid := o.delivery_minor;
  if v_paid > 0 then
    perform public._adjust_order_payment(o.id, -v_paid, 'delivery_reassignment', j.id);
    update public.orders set total_minor = total_minor - v_paid, delivery_minor = 0 where id = o.id;
  end if;
  update public.delivery_job_offers set status = 'withdrawn', updated_at = now() where job_id = j.id and status in ('selected','pending');
  update public.delivery_jobs set status = 'open', courier_id = null, assigned_at = null, pay_minor = 0, no_courier_notified_at = null where id = j.id;
  insert into public.notifications(user_id, kind, title, body, ref)
  values (o.customer_id, 'order', 'Nouveau livreur à choisir', 'Votre livreur n''est plus disponible. Le montant de sa livraison est de nouveau disponible dans votre portefeuille : choisissez une nouvelle offre depuis le suivi.', o.id);
  if v_old is not null then
    insert into public.notifications(user_id, kind, title, body, ref) values (v_old, 'job', 'Mission retirée', 'Cette mission vous a été retirée ; vous pouvez la reprendre en proposant de nouveau votre prix.', j.id);
  end if;
  return o.id;
end $$;
revoke all on function public._reopen_job(uuid,text) from public, anon, authenticated;

-- 4. CODES PAR RÔLE (même compte vendeur + client en test) et diagnostic de collecte
create or replace function public.get_order_pin_v83(p_order uuid, p_as text) returns text
language plpgsql security definer set search_path = public as $$
declare cust uuid; own uuid; r text; st text;
begin
  select o.customer_id, s.owner_id, o.status into cust, own, st from public.orders o join public.shops s on s.id = o.shop_id where o.id = p_order;
  if st is null or st in ('PENDING_PAYMENT','CANCELLED','REFUNDED') then return null; end if;
  if p_as = 'seller' and auth.uid() = own then
    update public.delivery_jobs set pickup_pin = public._gen_pin(), pickup_pin_issued_at = now(), failed = 0 where order_id = p_order and status in ('open','assigned') and pickup_pin_issued_at < now() - public._pin_validity();
    select pickup_pin into r from public.delivery_jobs where order_id = p_order;
  elsif p_as = 'customer' and auth.uid() = cust then
    update public.order_pins set pin = public._gen_pin(), issued_at = now(), failed = 0 where order_id = p_order and issued_at < now() - public._pin_validity();
    select pin into r from public.order_pins where order_id = p_order;
  end if;
  return r;
end $$;
revoke all on function public.get_order_pin_v83(uuid,text) from public, anon;
grant execute on function public.get_order_pin_v83(uuid,text) to authenticated;

create or replace function public.job_pickup_diagnostic(p_job uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare j public.delivery_jobs; o public.orders; v_paid boolean; v_msg text := null;
begin
  select * into j from public.delivery_jobs where id = p_job and courier_id = auth.uid();
  if j.id is null then return jsonb_build_object('ok', false, 'message', 'Mission introuvable ou non attribuée à vous.'); end if;
  select * into o from public.orders where id = j.order_id;
  v_paid := exists (select 1 from public.wallet_transactions t where t.reference = 'ORDER:' || o.id::text and t.kind = 'purchase' and t.status = 'successful' and t.amount_minor = o.total_minor and t.currency = o.currency);
  v_msg := case
    when j.status <> 'assigned' then 'La mission n''est pas en attente de collecte (statut : ' || j.status || ').'
    when o.status <> 'READY_FOR_PICKUP' then 'Le vendeur n''a pas encore marqué la commande « prête » (statut : ' || o.status || ').'
    when not v_paid then 'Le paiement de la commande ne correspond pas au total : contactez le support avec le numéro de commande.'
    when j.failed >= 5 then 'Trop de codes erronés : mission bloquée, contactez le support.'
    else null end;
  return jsonb_build_object('ok', v_msg is null, 'message', coalesce(v_msg, 'Tout est prêt : saisissez le code du vendeur ou scannez son QR.'), 'order_status', o.status, 'failed', j.failed);
end $$;
revoke all on function public.job_pickup_diagnostic(uuid) from public, anon;
grant execute on function public.job_pickup_diagnostic(uuid) to authenticated;

-- 5. NOTIFICATIONS : suppression RÉELLE
create or replace function public.delete_my_notifications(p_ids uuid[]) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  delete from public.notifications where user_id = auth.uid() and id = any(coalesce(p_ids, array[]::uuid[]));
  get diagnostics n = row_count; return n;
end $$;
revoke all on function public.delete_my_notifications(uuid[]) from public, anon;
grant execute on function public.delete_my_notifications(uuid[]) to authenticated;

create or replace function public.clear_my_notifications() returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  delete from public.notifications where user_id = auth.uid();
  get diagnostics n = row_count; return n;
end $$;
revoke all on function public.clear_my_notifications() from public, anon;
grant execute on function public.clear_my_notifications() to authenticated;

-- 6. HISTORIQUE : retirer de MA liste (clients, vendeurs, livreurs), y compris les commandes livrées
create or replace function public.hide_order_v83(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_owner uuid; v_courier uuid;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Commande introuvable'; end if;
  select s.owner_id into v_owner from public.shops s where s.id = o.shop_id;
  select j.courier_id into v_courier from public.delivery_jobs j where j.order_id = o.id;
  if auth.uid() <> o.customer_id and auth.uid() is distinct from v_owner and auth.uid() is distinct from v_courier then raise exception 'Commande introuvable'; end if;
  if o.status not in ('CANCELLED','REFUNDED','COMPLETED','DELIVERED','FAILED') then raise exception 'Seules les commandes terminées ou annulées peuvent être retirées de la liste'; end if;
  insert into public.hidden_orders_v71(user_id, order_id) values (auth.uid(), p_order) on conflict do nothing;
end $$;
revoke all on function public.hide_order_v83(uuid) from public, anon;
grant execute on function public.hide_order_v83(uuid) to authenticated;

create or replace function public.hide_all_finished_orders_v83(p_role text, p_shop uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_role not in ('customer','seller','courier') then raise exception 'Rôle invalide'; end if;
  if p_role = 'seller' and not exists (select 1 from public.shops s where s.id = p_shop and s.owner_id = auth.uid()) then raise exception 'Boutique introuvable'; end if;
  with ins as (
    insert into public.hidden_orders_v71(user_id, order_id)
    select auth.uid(), o.id from public.orders o
    where o.status in ('CANCELLED','REFUNDED','COMPLETED','DELIVERED','FAILED')
      and ((p_role = 'customer' and o.customer_id = auth.uid())
        or (p_role = 'seller' and o.shop_id = p_shop)
        or (p_role = 'courier' and exists (select 1 from public.delivery_jobs j where j.order_id = o.id and j.courier_id = auth.uid())))
    on conflict do nothing returning 1)
  select count(*) into n from ins;
  return n;
end $$;
revoke all on function public.hide_all_finished_orders_v83(text,uuid) from public, anon;
grant execute on function public.hide_all_finished_orders_v83(text,uuid) to authenticated;

-- 7. POIDS DES COLIS + DÉLAIS JUSQU'À 12 MOIS
alter table public.products add column if not exists weight_class text not null default 'light';
alter table public.products drop constraint if exists products_weight_class_check;
alter table public.products add constraint products_weight_class_check check (weight_class in ('light','medium','heavy','very_heavy'));
alter table public.shops drop constraint if exists shops_prep_minutes_check;
alter table public.shops add constraint shops_prep_minutes_check check (prep_minutes between 1 and 525600);

create or replace function public.seller_set_delivery_settings_v81(p_shop uuid, p_prep_minutes integer, p_immediate boolean, p_immediate_prep integer, p_fee_htg_minor bigint, p_fee_usd_minor bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_prep_minutes is null or p_prep_minutes < 1 or p_prep_minutes > 525600 then raise exception 'Délai de préparation standard invalide (1 minute à 12 mois)'; end if;
  if p_immediate_prep is null or p_immediate_prep < 5 or p_immediate_prep > 240 then raise exception 'Préparation immédiate invalide (5 à 240 minutes)'; end if;
  if (p_fee_htg_minor is not null and p_fee_htg_minor < 0) or (p_fee_usd_minor is not null and p_fee_usd_minor < 0) then raise exception 'Prix invalide'; end if;
  update public.shops set prep_minutes = p_prep_minutes, immediate_delivery_enabled = coalesce(p_immediate, false), immediate_prep_minutes = p_immediate_prep,
    immediate_fee_htg_minor = nullif(p_fee_htg_minor, 0), immediate_fee_usd_minor = nullif(p_fee_usd_minor, 0)
  where id = p_shop and owner_id = auth.uid();
  if not found then raise exception 'Boutique introuvable ou accès refusé'; end if;
end $$;
revoke all on function public.seller_set_delivery_settings_v81(uuid,integer,boolean,integer,bigint,bigint) from public, anon;
grant execute on function public.seller_set_delivery_settings_v81(uuid,integer,boolean,integer,bigint,bigint) to authenticated;

create or replace function public.seller_set_product_options_v83(p_product uuid, p_immediate_ok boolean, p_prep_minutes integer, p_weight text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_prep_minutes is not null and (p_prep_minutes < 1 or p_prep_minutes > 525600) then raise exception 'Délai invalide (1 minute à 12 mois)'; end if;
  if p_weight not in ('light','medium','heavy','very_heavy') then raise exception 'Catégorie de poids invalide'; end if;
  update public.products p set immediate_ok = coalesce(p_immediate_ok, false), prep_minutes = p_prep_minutes, weight_class = p_weight
  where p.id = p_product and exists (select 1 from public.shops s where s.id = p.shop_id and s.owner_id = auth.uid());
  if not found then raise exception 'Produit introuvable ou accès refusé'; end if;
end $$;
revoke all on function public.seller_set_product_options_v83(uuid,boolean,integer,text) from public, anon;
grant execute on function public.seller_set_product_options_v83(uuid,boolean,integer,text) to authenticated;

create or replace function public.order_full_details(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare uid uuid := auth.uid(); o public.orders; s public.shops; j public.delivery_jobs; v_full boolean; preview boolean := false; items jsonb;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Commande introuvable'; end if;
  select * into s from public.shops where id = o.shop_id;
  select * into j from public.delivery_jobs where order_id = o.id;
  v_full := o.customer_id = uid or s.owner_id = uid or (j.courier_id is not null and j.courier_id = uid) or public.admin_unlocked();
  if not v_full then
    if j.id is not null and j.status = 'open' and public._is_approved_courier() and o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP') then preview := true;
    else raise exception 'Accès refusé'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'name', i.name, 'variant', i.variant_label, 'weight_class', (select p.weight_class from public.products p where p.id = i.product_id), 'qty', i.qty, 'unit_minor', i.unit_minor, 'product_id', i.product_id,
      'image_url', (select m.url from public.product_media m where m.product_id = i.product_id and m.kind = 'image' order by m.position limit 1),
      'video_url', (select m.url from public.product_media m where m.product_id = i.product_id and m.kind = 'video' order by m.position limit 1)) order by i.name), '[]'::jsonb)
    into items from public.order_items i where i.order_id = o.id;
  return jsonb_build_object(
    'preview', preview,
    'id', o.id, 'status', o.status, 'mode', o.delivery_mode, 'currency', o.currency, 'total_minor', o.total_minor, 'items_minor', o.items_minor, 'delivery_minor', o.delivery_minor,
    'speed', o.delivery_speed, 'promised_minutes', o.promised_minutes, 'kind', o.delivery_kind, 'created_at', o.created_at,
    'landmark', case when preview then null else o.delivery_landmark end,
    'address', case when preview then null else o.delivery_address end,
    'lat', case when preview then null else o.delivery_lat end, 'lng', case when preview then null else o.delivery_lng end,
    'recipient', case when preview then null else o.delivery_recipient end,
    'customer_phone', case when preview then null else coalesce(o.delivery_phone, (select p.phone from public.profiles p where p.id = o.customer_id)) end,
    'customer_whatsapp', case when preview then null else coalesce(o.delivery_whatsapp, (select p.whatsapp from public.profiles p where p.id = o.customer_id)) end,
    'shop', jsonb_build_object('id', s.id, 'name', s.name, 'city', s.city, 'lat', s.lat, 'lng', s.lng, 'prep_minutes', s.prep_minutes),
    'weight_class', (select case max(case p.weight_class when 'very_heavy' then 4 when 'heavy' then 3 when 'medium' then 2 else 1 end) when 4 then 'very_heavy' when 3 then 'heavy' when 2 then 'medium' else 'light' end from public.order_items i join public.products p on p.id = i.product_id where i.order_id = o.id),
    'items', items,
    'job', case when j.id is null then null else jsonb_build_object('id', j.id, 'status', j.status, 'pay_minor', j.pay_minor) end);
end $$;
revoke all on function public.order_full_details(uuid) from public, anon;
grant execute on function public.order_full_details(uuid) to authenticated;

-- 8. LIVREURS ATTITRÉS (boutiques et utilisateurs) + MODE DE DIFFUSION DES MISSIONS
alter table public.shops add column if not exists courier_mode text not null default 'open';
alter table public.shops drop constraint if exists shops_courier_mode_check;
alter table public.shops add constraint shops_courier_mode_check check (courier_mode in ('open','attached_first','attached_only'));

create table if not exists public.attached_couriers (
  id uuid primary key default gen_random_uuid(),
  owner_user uuid references auth.users(id) on delete cascade,
  owner_shop uuid references public.shops(id) on delete cascade,
  courier_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  check ((owner_user is not null)::int + (owner_shop is not null)::int = 1)
);
create unique index if not exists attached_couriers_user_uq on public.attached_couriers(owner_user, courier_id) where owner_user is not null;
create unique index if not exists attached_couriers_shop_uq on public.attached_couriers(owner_shop, courier_id) where owner_shop is not null;
alter table public.attached_couriers enable row level security;
revoke all on public.attached_couriers from anon, authenticated;

create or replace function public.search_courier(p_query text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare q text := trim(coalesce(p_query,'')); digits text; v_id uuid; v_name text; v_tr text; v_zone text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if length(q) < 5 then raise exception 'Saisissez le numéro de téléphone ou l''e-mail complet du livreur'; end if;
  digits := regexp_replace(q, '[^0-9]', '', 'g');
  select a.user_id, coalesce(a.full_name, p.display_name), a.transport, a.zone into v_id, v_name, v_tr, v_zone
  from public.courier_applications a
  join public.profiles p on p.id = a.user_id
  join auth.users u on u.id = a.user_id
  where a.status = 'approved'
    and ((position('@' in q) > 0 and lower(u.email) = lower(q))
         or (length(digits) >= 8 and right(regexp_replace(coalesce(a.phone, p.phone, ''), '[^0-9]', '', 'g'), 8) = right(digits, 8)))
  order by a.created_at desc limit 1;
  if v_id is null then raise exception 'Aucun livreur approuvé trouvé avec ces coordonnées'; end if;
  return jsonb_build_object('id', v_id, 'name', v_name, 'transport', v_tr, 'zone', v_zone);
end $$;
revoke all on function public.search_courier(text) from public, anon;
grant execute on function public.search_courier(text) to authenticated;

create or replace function public.attach_courier(p_courier uuid, p_shop uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.courier_applications where user_id = p_courier and status = 'approved') then raise exception 'Ce livreur n''est pas approuvé'; end if;
  if p_shop is not null then
    if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Boutique introuvable ou accès refusé'; end if;
    insert into public.attached_couriers(owner_shop, courier_id) values (p_shop, p_courier) on conflict do nothing;
    select name into v_name from public.shops where id = p_shop;
  else
    if p_courier = auth.uid() then raise exception 'Vous ne pouvez pas vous attitrer vous-même'; end if;
    insert into public.attached_couriers(owner_user, courier_id) values (auth.uid(), p_courier) on conflict do nothing;
    select display_name into v_name from public.profiles where id = auth.uid();
  end if;
  insert into public.notifications(user_id, kind, title, body) values (p_courier, 'courier', 'Vous êtes livreur attitré', coalesce(v_name, 'Un client') || ' vous a ajouté comme livreur attitré : vous verrez ses missions en priorité.');
end $$;
revoke all on function public.attach_courier(uuid,uuid) from public, anon;
grant execute on function public.attach_courier(uuid,uuid) to authenticated;

create or replace function public.detach_courier(p_courier uuid, p_shop uuid default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_shop is not null then
    if not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Boutique introuvable ou accès refusé'; end if;
    delete from public.attached_couriers where owner_shop = p_shop and courier_id = p_courier;
  else
    delete from public.attached_couriers where owner_user = auth.uid() and courier_id = p_courier;
  end if;
end $$;
revoke all on function public.detach_courier(uuid,uuid) from public, anon;
grant execute on function public.detach_courier(uuid,uuid) to authenticated;

create or replace function public.list_attached_couriers(p_shop uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_shop is not null and not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Boutique introuvable ou accès refusé'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('courier_id', c.courier_id, 'name', coalesce(a.full_name, p.display_name), 'transport', a.transport, 'zone', a.zone, 'since', c.created_at) order by c.created_at desc)
    from public.attached_couriers c
    left join lateral (select x.full_name, x.transport, x.zone from public.courier_applications x where x.user_id = c.courier_id and x.status = 'approved' order by x.created_at desc limit 1) a on true
    left join public.profiles p on p.id = c.courier_id
    where (p_shop is not null and c.owner_shop = p_shop) or (p_shop is null and c.owner_user = auth.uid())), '[]'::jsonb);
end $$;
revoke all on function public.list_attached_couriers(uuid) from public, anon;
grant execute on function public.list_attached_couriers(uuid) to authenticated;

create or replace function public.seller_set_courier_mode(p_shop uuid, p_mode text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_mode not in ('open','attached_first','attached_only') then raise exception 'Mode invalide'; end if;
  update public.shops set courier_mode = p_mode where id = p_shop and owner_id = auth.uid();
  if not found then raise exception 'Boutique introuvable ou accès refusé'; end if;
end $$;
revoke all on function public.seller_set_courier_mode(uuid,text) from public, anon;
grant execute on function public.seller_set_courier_mode(uuid,text) to authenticated;

drop function if exists public.list_open_jobs_v80();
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

-- 9. TRANSFERT D'ARGENT ENTRE UTILISATEURS (portefeuille à portefeuille, même devise)
insert into public.platform_settings(key, value) values ('p2p_daily_limit_htg_minor','5000000'), ('p2p_daily_limit_usd_minor','50000'), ('p2p_requires_kyc','0')
on conflict (key) do nothing;

create table if not exists public.wallet_recipient_lookups (user_id uuid not null, at timestamptz not null default now());
create index if not exists wallet_recipient_lookups_idx on public.wallet_recipient_lookups(user_id, at desc);
alter table public.wallet_recipient_lookups enable row level security;
revoke all on public.wallet_recipient_lookups from anon, authenticated;

create or replace function public.find_wallet_recipient(p_query text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare q text := trim(coalesce(p_query,'')); digits text; v_id uuid; v_name text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if length(q) < 5 then raise exception 'Saisissez le numéro de téléphone ou l''e-mail complet du destinataire'; end if;
  if (select count(*) from public.wallet_recipient_lookups where user_id = auth.uid() and at > now() - interval '1 hour') >= 20 then raise exception 'Trop de recherches : réessayez dans une heure'; end if;
  insert into public.wallet_recipient_lookups(user_id) values (auth.uid());
  digits := regexp_replace(q, '[^0-9]', '', 'g');
  select p.id, p.display_name into v_id, v_name
  from public.profiles p left join auth.users u on u.id = p.id
  where p.id <> auth.uid() and coalesce(p.account_status, 'active') = 'active' and not coalesce(p.suspended, false)
    and ((position('@' in q) > 0 and lower(u.email) = lower(q))
         or (length(digits) >= 8 and right(regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g'), 8) = right(digits, 8)))
  limit 1;
  if v_id is null then raise exception 'Aucun compte trouvé avec ces coordonnées'; end if;
  return jsonb_build_object('id', v_id, 'name', coalesce(v_name, 'Utilisateur HAITIKET'));
end $$;
revoke all on function public.find_wallet_recipient(text) from public, anon;
grant execute on function public.find_wallet_recipient(text) to authenticated;

create or replace function public.wallet_transfer(p_to uuid, p_currency text, p_amount_minor bigint, p_request uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); a_from uuid; a_to uuid; bal bigint; v_min bigint; v_limit bigint; v_sent bigint; ref_out text; ref_in text;
        v_from_name text; v_to_name text; v_kyc text; v_note text;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if p_request is null then raise exception 'Identifiant de demande manquant'; end if;
  if p_to is null or p_to = uid then raise exception 'Destinataire invalide'; end if;
  if p_currency not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  v_min := case when p_currency = 'HTG' then 2000 else 100 end;
  if p_amount_minor is null or p_amount_minor < v_min then raise exception 'Montant minimum : % %', (v_min / 100), p_currency; end if;
  if not exists (select 1 from public.profiles where id = p_to and coalesce(account_status,'active') = 'active' and not coalesce(suspended,false)) then raise exception 'Le destinataire ne peut pas recevoir d''argent'; end if;
  if exists (select 1 from public.profiles where id = uid and (coalesce(account_status,'active') <> 'active' or coalesce(suspended,false))) then raise exception 'Votre compte ne peut pas envoyer d''argent'; end if;
  select coalesce(value,'0') into v_kyc from public.platform_settings where key = 'p2p_requires_kyc';
  if v_kyc = '1' and not exists (select 1 from public.identity_verifications v where v.user_id = uid and v.status = 'approved') then raise exception 'Vérification d''identité requise pour envoyer de l''argent'; end if;
  ref_out := 'P2P:' || p_request::text || ':OUT'; ref_in := 'P2P:' || p_request::text || ':IN';
  if exists (select 1 from public.wallet_transactions where reference = ref_out and user_id = uid) then return jsonb_build_object('status','already_done'); end if;
  v_limit := coalesce((select nullif(value,'')::bigint from public.platform_settings where key = case when p_currency = 'HTG' then 'p2p_daily_limit_htg_minor' else 'p2p_daily_limit_usd_minor' end), 0);
  select coalesce(sum(amount_minor), 0) into v_sent from public.wallet_transactions where user_id = uid and currency = p_currency and kind = 'purchase' and status = 'successful'
    and metadata->>'purpose' = 'p2p_transfer' and created_at > now() - interval '24 hours';
  if v_limit > 0 and v_sent + p_amount_minor > v_limit then raise exception 'Limite quotidienne de transfert atteinte (% %)', (v_limit / 100), p_currency; end if;
  insert into public.wallet_accounts(user_id, currency) values (uid, p_currency) on conflict do nothing;
  insert into public.wallet_accounts(user_id, currency) values (p_to, p_currency) on conflict do nothing;
  perform 1 from public.wallet_accounts where user_id in (uid, p_to) and currency = p_currency order by id for update;
  select id into a_from from public.wallet_accounts where user_id = uid and currency = p_currency;
  select id into a_to from public.wallet_accounts where user_id = p_to and currency = p_currency;
  bal := public._wallet_balance_minor(a_from);
  if bal < p_amount_minor then raise exception 'Solde % insuffisant', p_currency; end if;
  v_note := nullif(left(trim(coalesce(p_note,'')), 140), '');
  select display_name into v_from_name from public.profiles where id = uid;
  select display_name into v_to_name from public.profiles where id = p_to;
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_from, uid, ref_out, 'purchase', 'successful', p_amount_minor, p_currency, 'internal', jsonb_build_object('purpose','p2p_transfer','direction','out','counterparty',p_to,'counterparty_name',v_to_name,'note',v_note));
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_to, p_to, ref_in, 'adjustment', 'successful', p_amount_minor, p_currency, 'internal', jsonb_build_object('purpose','p2p_transfer','direction','in','counterparty',uid,'counterparty_name',v_from_name,'note',v_note));
  insert into public.notifications(user_id, kind, title, body) values
    (p_to, 'wallet', 'Argent reçu', 'Vous avez reçu ' || (p_amount_minor / 100.0)::numeric(14,2) || ' ' || p_currency || ' de ' || coalesce(v_from_name, 'un utilisateur') || coalesce(' : ' || v_note, '') || '.'),
    (uid, 'wallet', 'Transfert envoyé', (p_amount_minor / 100.0)::numeric(14,2) || ' ' || p_currency || ' envoyés à ' || coalesce(v_to_name, 'un utilisateur') || '.');
  return jsonb_build_object('status','done','to_name',v_to_name,'amount_minor',p_amount_minor,'currency',p_currency);
end $$;
revoke all on function public.wallet_transfer(uuid,text,bigint,uuid,text) from public, anon;
grant execute on function public.wallet_transfer(uuid,text,bigint,uuid,text) to authenticated;

-- 10. OBSTACLES ROUTIERS signalés par les utilisateurs
create table if not exists public.road_hazards (
  id uuid primary key default gen_random_uuid(),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  kind text not null check (kind in ('accident','roadblock','flood','police','construction','traffic','other')),
  note text, reported_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(), expires_at timestamptz not null default now() + interval '3 hours',
  active boolean not null default true
);
create index if not exists road_hazards_active_idx on public.road_hazards(active, expires_at);
create table if not exists public.road_hazard_votes (
  hazard_id uuid not null references public.road_hazards(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  vote text not null check (vote in ('confirm','dismiss')),
  primary key (hazard_id, user_id)
);
alter table public.road_hazards enable row level security;
alter table public.road_hazard_votes enable row level security;
revoke all on public.road_hazards, public.road_hazard_votes from anon, authenticated;

create or replace function public.report_road_hazard(p_lat double precision, p_lng double precision, p_kind text, p_note text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if (select count(*) from public.road_hazards where reported_by = auth.uid() and created_at > now() - interval '1 hour') >= 10 then raise exception 'Trop de signalements : réessayez plus tard'; end if;
  insert into public.road_hazards(lat, lng, kind, note, reported_by) values (p_lat, p_lng, p_kind, nullif(left(trim(coalesce(p_note,'')), 140), ''), auth.uid()) returning id into v;
  insert into public.road_hazard_votes(hazard_id, user_id, vote) values (v, auth.uid(), 'confirm');
  return v;
end $$;
revoke all on function public.report_road_hazard(double precision,double precision,text,text) from public, anon;
grant execute on function public.report_road_hazard(double precision,double precision,text,text) to authenticated;

create or replace function public.list_road_hazards(p_lat double precision, p_lng double precision, p_radius_km double precision default 15)
returns table(id uuid, lat double precision, lng double precision, kind text, note text, age_min integer, confirmations bigint, dismissals bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  return query
  select h.id, h.lat, h.lng, h.kind, h.note, (extract(epoch from (now() - h.created_at)) / 60)::int,
         (select count(*) from public.road_hazard_votes v where v.hazard_id = h.id and v.vote = 'confirm'),
         (select count(*) from public.road_hazard_votes v where v.hazard_id = h.id and v.vote = 'dismiss')
  from public.road_hazards h
  where h.active and h.expires_at > now() and public._km(p_lat, p_lng, h.lat, h.lng) <= least(coalesce(p_radius_km, 15), 60)
  order by h.created_at desc limit 100;
end $$;
revoke all on function public.list_road_hazards(double precision,double precision,double precision) from public, anon;
grant execute on function public.list_road_hazards(double precision,double precision,double precision) to authenticated;

create or replace function public.vote_road_hazard(p_id uuid, p_vote text) returns void
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_vote not in ('confirm','dismiss') then raise exception 'Vote invalide'; end if;
  insert into public.road_hazard_votes(hazard_id, user_id, vote) values (p_id, auth.uid(), p_vote)
  on conflict (hazard_id, user_id) do update set vote = excluded.vote;
  if p_vote = 'confirm' then
    update public.road_hazards set expires_at = least(expires_at + interval '1 hour', created_at + interval '12 hours') where id = p_id and active;
  else
    select count(*) into n from public.road_hazard_votes where hazard_id = p_id and vote = 'dismiss';
    if n >= 2 then update public.road_hazards set active = false where id = p_id; end if;
  end if;
end $$;
revoke all on function public.vote_road_hazard(uuid,text) from public, anon;
grant execute on function public.vote_road_hazard(uuid,text) to authenticated;
