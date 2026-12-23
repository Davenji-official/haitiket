-- HAITIKET V90 — à appliquer APRÈS 0083. Idempotent.
-- 1. « Je ne veux plus être livreur » : le déclencheur de contrôle KYC plantait (record "new" has no field "is_official").
-- 2. Propriétaire de la boutique officielle : Bazar sans forfait à payer.
-- 3. État des codes (collecte / remise) : un code déjà utilisé est grisé côté application.
-- 4. Remboursements de retard et livreurs introuvables : traitement SERVEUR toutes les 5 minutes (plus besoin que quelqu'un ouvre l'application).
-- 5. Réaffectation de livreur : messages précis et alerte administrateur si le colis est déjà collecté.
-- 6. Durcissement : les fonctions réservées aux utilisateurs connectés ne sont plus exécutables par les visiteurs.

-- ===== 1. DÉCLENCHEUR KYC =====
create or replace function public.guard_verified_activation_v60()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  if tg_table_name = 'shops' then
    if new.status = 'active' and old.status is distinct from 'active' and not coalesce(new.is_official, false) and coalesce(new.kind, 'pro') <> 'platform' then
      if not exists (select 1 from public.identity_verifications iv where iv.user_id = new.owner_id and iv.status = 'approved') then
        raise exception 'approved_kyc_required_before_shop_activation';
      end if;
      new.verified_at := coalesce(new.verified_at, now());
    end if;
  elsif tg_table_name = 'courier_applications' then
    if new.status = 'approved' and old.status is distinct from 'approved' then
      if not exists (select 1 from public.identity_verifications iv where iv.user_id = new.user_id and iv.status = 'approved') then
        raise exception 'approved_kyc_required_before_courier_approval';
      end if;
      new.verified_at := coalesce(new.verified_at, now());
    end if;
  end if;
  return new;
end $$;
revoke all on function public.guard_verified_activation_v60() from public, anon, authenticated;

-- ===== 2. BAZAR OFFERT AU PROPRIÉTAIRE DE LA BOUTIQUE OFFICIELLE =====
create or replace function public._is_official_owner_v90(p_uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.shops where owner_id = p_uid and (is_official or kind = 'platform')) $$;
revoke all on function public._is_official_owner_v90(uuid) from public, anon, authenticated;

create or replace function public._ensure_official_pass_v90(p_uid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_official_owner_v90(p_uid) then return; end if;
  insert into public.bazar_passes(user_id, paid_until) values (p_uid, now() + interval '3650 days')
    on conflict (user_id) do update set paid_until = greatest(public.bazar_passes.paid_until, excluded.paid_until), updated_at = now();
  perform set_config('haitiket.system', '1', true);
  update public.products x set paid_until = (select paid_until from public.bazar_passes where user_id = p_uid)
    from public.shops s where x.shop_id = s.id and s.owner_id = p_uid and s.kind = 'personal' and x.source = 'bazar' and x.status = 'published';
end $$;
revoke all on function public._ensure_official_pass_v90(uuid) from public, anon, authenticated;

create or replace function public.bazar_pass_status_v87() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'active', public._is_official_owner_v90(auth.uid()) or coalesce((select paid_until > now() from public.bazar_passes where user_id = auth.uid()), false),
    'free_official', public._is_official_owner_v90(auth.uid()),
    'paid_until', case when public._is_official_owner_v90(auth.uid()) then null else (select paid_until from public.bazar_passes where user_id = auth.uid()) end,
    'fee_usd', (select nullif(value, '')::numeric from public.platform_settings where key = 'bazar_fee_usd'),
    'max_listings', coalesce((select nullif(value, '')::int from public.platform_settings where key = 'bazar_max_listings'), 10)) $$;
revoke all on function public.bazar_pass_status_v87() from public, anon;
grant execute on function public.bazar_pass_status_v87() to authenticated;

create or replace function public.pay_bazar_listing_from_wallet(p_product uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); p public.products; sh public.shops; fee numeric; amt bigint := 0; aid uuid; bal bigint; ref text;
        v_prev timestamptz; v_until timestamptz; v_charged boolean := false;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  perform public._ensure_official_pass_v90(uid);
  select * into p from public.products where id = p_product for update;
  if p.id is null or p.source <> 'bazar' then raise exception 'Annonce Bazar introuvable'; end if;
  select * into sh from public.shops where id = p.shop_id and owner_id = uid for share;
  if sh.id is null then raise exception 'Cette annonce ne vous appartient pas'; end if;
  if p.status in ('blocked','removed') then raise exception 'Annonce bloquée ou supprimée'; end if;
  if p.status = 'published' and p.paid_until is not null and p.paid_until > now() then
    raise exception 'Cette annonce est déjà publiée jusqu’au %', to_char(p.paid_until, 'YYYY-MM-DD');
  end if;
  select paid_until into v_prev from public.bazar_passes where user_id = uid for update;
  if v_prev is not null and v_prev > now() then
    v_until := v_prev; -- forfait actif : publication gratuite
  else
    select value::numeric into fee from public.platform_settings where key = 'bazar_fee_usd';
    if fee is null or fee <= 0 then raise exception 'Frais Bazar non configurés'; end if;
    amt := round(fee * 100)::bigint;
    insert into public.wallet_accounts(user_id, currency) values (uid, 'USD') on conflict (user_id, currency) do nothing;
    select id into aid from public.wallet_accounts where user_id = uid and currency = 'USD' for update;
    bal := public._wallet_balance_minor(aid);
    if bal < amt then raise exception 'Solde USD insuffisant : disponible %, requis % centimes', bal, amt; end if;
    ref := 'BAZAR_PASS:' || uid::text || ':' || coalesce(to_char(v_prev, 'YYYYMMDDHH24MISSUS'), 'never');
    insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
    values (aid, uid, ref, 'purchase', 'successful', amt, 'USD', 'internal',
            jsonb_build_object('purpose', 'bazar_listing', 'pass', true, 'product_id', p.id, 'shop_id', p.shop_id, 'duration_days', 14));
    v_until := now() + interval '14 days';
    insert into public.bazar_passes(user_id, paid_until) values (uid, v_until)
      on conflict (user_id) do update set paid_until = excluded.paid_until, updated_at = now();
    v_charged := true;
  end if;
  perform set_config('haitiket.system', '1', true);
  update public.products set status = 'published', paid_until = v_until where id = p.id;
  if v_charged then
    -- un seul paiement réactive aussi les autres annonces publiées de la personne
    update public.products x set paid_until = v_until
    from public.shops s
    where x.shop_id = s.id and s.owner_id = uid and s.kind = 'personal' and x.source = 'bazar' and x.status = 'published' and x.id <> p.id;
  end if;
  return jsonb_build_object('success', true, 'currency', 'USD', 'amount_minor', amt, 'paid_until', v_until, 'free_with_pass', not v_charged);
end $$;
revoke all on function public.pay_bazar_listing_from_wallet(uuid) from public, anon;
grant execute on function public.pay_bazar_listing_from_wallet(uuid) to authenticated;

create or replace function public.pay_bazar_pass_from_wallet() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); fee numeric; amt bigint; aid uuid; bal bigint; v_prev timestamptz; v_until timestamptz; ref text; n int;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where owner_id = uid and kind = 'personal' and status = 'active') then raise exception 'Ouvrez d’abord votre Bazar'; end if;
  if public._is_official_owner_v90(uid) then
    perform public._ensure_official_pass_v90(uid);
    return jsonb_build_object('success', true, 'free_official', true, 'amount_minor', 0);
  end if;
  select paid_until into v_prev from public.bazar_passes where user_id = uid for update;
  if v_prev is not null and v_prev > now() then raise exception 'Votre forfait Bazar est déjà actif jusqu’au %', to_char(v_prev, 'YYYY-MM-DD'); end if;
  select value::numeric into fee from public.platform_settings where key = 'bazar_fee_usd';
  if fee is null or fee <= 0 then raise exception 'Frais Bazar non configurés'; end if;
  amt := round(fee * 100)::bigint;
  insert into public.wallet_accounts(user_id, currency) values (uid, 'USD') on conflict (user_id, currency) do nothing;
  select id into aid from public.wallet_accounts where user_id = uid and currency = 'USD' for update;
  bal := public._wallet_balance_minor(aid);
  if bal < amt then raise exception 'Solde USD insuffisant : il faut % USD', to_char(amt / 100.0, 'FM999999990.00'); end if;
  ref := 'BAZAR_PASS:' || uid::text || ':' || coalesce(to_char(v_prev, 'YYYYMMDDHH24MISSUS'), 'never');
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (aid, uid, ref, 'purchase', 'successful', amt, 'USD', 'internal', jsonb_build_object('purpose', 'bazar_listing', 'pass', true, 'duration_days', 14));
  v_until := now() + interval '14 days';
  insert into public.bazar_passes(user_id, paid_until) values (uid, v_until)
    on conflict (user_id) do update set paid_until = excluded.paid_until, updated_at = now();
  perform set_config('haitiket.system', '1', true);
  update public.products x set paid_until = v_until
    from public.shops s
   where x.shop_id = s.id and s.owner_id = uid and s.kind = 'personal' and x.source = 'bazar' and x.status = 'published';
  get diagnostics n = row_count;
  return jsonb_build_object('success', true, 'paid_until', v_until, 'amount_minor', amt, 'reactivated', n);
end $$;
revoke all on function public.pay_bazar_pass_from_wallet() from public, anon;
grant execute on function public.pay_bazar_pass_from_wallet() to authenticated;

-- ===== 3. ÉTAT DES CODES =====
create or replace function public.order_code_state_v90(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o public.orders; j public.delivery_jobs; v_owner uuid;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then return jsonb_build_object('pickup_used', false, 'delivery_used', false); end if;
  select owner_id into v_owner from public.shops where id = o.shop_id;
  select * into j from public.delivery_jobs where order_id = p_order order by created_at desc limit 1;
  if auth.uid() is null or auth.uid() not in (o.customer_id, v_owner) and not coalesce((select true from public.delivery_jobs x where x.order_id = p_order and x.courier_id = auth.uid() limit 1), false) then
    raise exception 'Accès refusé';
  end if;
  return jsonb_build_object(
    'job_status', j.status,
    'pickup_used', j.id is not null and j.status in ('picked_up', 'delivered'),
    'delivery_used', o.status in ('DELIVERED', 'COMPLETED') or (j.id is not null and j.status = 'delivered'));
end $$;
revoke all on function public.order_code_state_v90(uuid) from public, anon;
grant execute on function public.order_code_state_v90(uuid) to authenticated;

-- ===== 4. TRAITEMENT SERVEUR AUTOMATIQUE =====
create or replace function public.process_late_orders_cron_v90() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record; n integer := 0; m integer := 0;
begin
  for r in
    select o.id from public.orders o
     where o.status in ('PAID','CONFIRMED','PREPARING','READY_FOR_PICKUP','IN_TRANSIT')
       and o.delivery_due_at is not null and o.delivery_due_at < now()
     order by o.delivery_due_at limit 50
  loop
    begin
      if public._refund_late_order_v72(r.id, null, 'auto_late') then n := n + 1; end if;
    exception when others then null; end;
  end loop;
  begin m := public.process_unassigned_jobs(); exception when others then m := 0; end;
  begin perform public.rotate_expired_pins(); exception when others then null; end;
  return jsonb_build_object('refunded', n, 'unassigned_notified', m);
end $$;
revoke all on function public.process_late_orders_cron_v90() from public, anon, authenticated;

do $$
begin
  perform cron.unschedule('haitiket-late-orders-v90');
exception when others then null;
end $$;
do $$
begin
  perform cron.schedule('haitiket-late-orders-v90', '*/5 * * * *', 'select public.process_late_orders_cron_v90()');
exception when others then
  raise notice 'pg_cron indisponible : activez l''extension pg_cron (Database > Extensions) puis rejouez ce fichier. Sans cela, les remboursements de retard restent déclenchés à l''ouverture de l''application.';
end $$;

-- ===== 5. RÉAFFECTATION =====
create or replace function public.customer_request_reassignment(p_order uuid, p_reason text default null) returns void
language plpgsql security definer set search_path = public as $$
declare o public.orders; j public.delivery_jobs; cs public.courier_status; v_min integer := 20; v_stale boolean;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  select * into o from public.orders where id = p_order;
  if o.id is null or o.customer_id <> auth.uid() then raise exception 'Commande introuvable'; end if;
  select * into j from public.delivery_jobs where order_id = o.id;
  if j.id is null then raise exception 'Aucune livraison associée à cette commande.'; end if;
  if j.status = 'open' then raise exception 'Aucun livreur n’a encore été choisi : choisissez une offre depuis le suivi.'; end if;
  if j.status = 'picked_up' then
    begin
      insert into public.notifications(user_id, kind, title, body, ref)
      select ur.user_id, 'order', 'Livreur injoignable après collecte', 'Le client demande une réaffectation alors que la collecte est confirmée (commande ' || o.id::text || ').', o.id
        from public.user_roles ur where ur.role = 'admin';
    exception when others then null; end;
    raise exception 'Le livreur a confirmé la collecte du colis (code du vendeur validé), la réaffectation automatique n’est plus possible. L’administration a été alertée pour intervenir.';
  end if;
  if j.status <> 'assigned' then raise exception 'La livraison est déjà terminée ou annulée (statut : %).', j.status; end if;
  select coalesce(nullif(value,'')::int, 20) into v_min from public.platform_settings where key = 'reassign_after_minutes';
  select * into cs from public.courier_status where user_id = j.courier_id;
  v_stale := cs.user_id is null or not coalesce(cs.available, false) or cs.location_updated_at is null or cs.location_updated_at < now() - interval '15 minutes';
  if not v_stale and j.assigned_at > now() - make_interval(mins => v_min) then
    raise exception 'Le livreur a été choisi il y a moins de % minutes et reste joignable : contactez-le d''abord (appel / WhatsApp).', v_min;
  end if;
  perform public._reopen_job(j.id, coalesce(nullif(trim(p_reason),''), 'demande du client'));
end $$;
revoke all on function public.customer_request_reassignment(uuid,text) from public, anon;
grant execute on function public.customer_request_reassignment(uuid,text) to authenticated;

-- ===== 6. DURCISSEMENT DES DROITS D'EXÉCUTION =====
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname = any(array[
        'admin_create_coupon','admin_dashboard','admin_mark_refund','admin_queue_refund','admin_reply_ticket','admin_resolve_dispute',
        'admin_resolve_report','admin_search_users','admin_set_coupon_active','admin_set_status','admin_set_user_suspended','admin_unlock',
        'apply_referral','cancel_order','confirm_handover','create_orders','create_review','create_wallet_topup','ensure_personal_shop',
        'get_order_pin','mark_notifications_read','my_jobs','my_referral','my_wallet','my_wallet_v2','open_dispute','prepare_wallet_withdrawal',
        'request_cancellation','seller_set_order_status','set_courier_available','set_default_address','set_shop_location',
        'shop_create_coupon','shop_set_coupon_active','start_conversation','submit_report','toggle_follow','update_shop_branding'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end $$;
