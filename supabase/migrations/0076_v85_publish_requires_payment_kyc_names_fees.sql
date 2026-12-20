-- HAITIKET V85 — à appliquer APRÈS 0075. Idempotent.
--  1. Abonnement boutique et paiement Bazar OBLIGATOIRES avant toute publication (contrôle côté base, pas seulement dans l'app).
--  2. KYC : verso obligatoire pour CIN/NINU et permis (passeport : recto seul).
--  3. Noms d'utilisateur uniques (insensibles à la casse/espaces) + suggestions ; suggestions aussi pour les noms de boutique.
--  4. Frais d'envoi d'argent paramétrables (p2p_fee_bps, p2p_fee_min_*), minimum 1 HTG / 1 USD conservé.

-- ===== 1. PUBLICATION SOUMISE AU PAIEMENT =====
insert into public.platform_settings(key, value) values ('enforce_shop_plan', 'true')
on conflict (key) do update set value = 'true', updated_at = now();

create or replace function public._guard_product() returns trigger language plpgsql security definer set search_path = public as $$
declare sh public.shops%rowtype; v_publishing boolean;
begin
  if coalesce(current_setting('haitiket.system', true), '') = '1' then return new; end if;
  if tg_op = 'INSERT' then
    if new.source = 'bazar' then new.status := 'draft'; new.paid_until := null; end if;
  else
    new.source := old.source;
    if old.source = 'bazar' then new.paid_until := old.paid_until; end if;
    if old.status in ('blocked','removed') and new.status <> old.status then raise exception 'Produit bloqué : contactez le support'; end if;
  end if;
  v_publishing := new.status = 'published' and (tg_op = 'INSERT' or old.status is distinct from 'published');
  if v_publishing then
    if new.source = 'bazar' then
      if new.paid_until is null or new.paid_until <= now() then raise exception 'bazar_payment_required'; end if;
    else
      select * into sh from public.shops where id = new.shop_id;
      if found and not (coalesce(sh.is_official, false) or sh.kind = 'platform') then
        if sh.kind = 'personal' then raise exception 'personal_shop_marketplace_forbidden'; end if;
        if sh.plan_paid_until is null or sh.plan_paid_until <= now() then raise exception 'shop_plan_required'; end if;
      end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists products_guard on public.products;
create trigger products_guard before insert or update on public.products for each row execute function public._guard_product();

-- ===== 2. KYC RECTO / VERSO =====
alter table public.identity_verifications add column if not exists identity_document_back_path text;

create or replace function public.submit_identity_verification_v84(
  p_dob date, p_document_type text, p_document_path text, p_document_back_path text, p_birth_certificate_path text,
  p_guardian_name text, p_guardian_dob date, p_guardian_document_path text, p_recent_photo_path text
) returns uuid language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); v_id uuid; v_age integer; v_needs_back boolean;
begin
  if uid is null then raise exception 'authentication_required'; end if;
  v_age := coalesce(extract(year from age(current_date, p_dob))::integer, -1);
  v_needs_back := v_age >= 18 and p_document_type in ('cin_ninu','drivers_license');
  if v_needs_back and (p_document_back_path is null or p_document_back_path not like uid::text || '/%'
     or not exists (select 1 from storage.objects where bucket_id = 'kyc-private' and name = p_document_back_path)) then
    raise exception 'identity_back_required';
  end if;
  v_id := public.submit_identity_verification_v60(p_dob, p_document_type, p_document_path, p_birth_certificate_path,
            p_guardian_name, p_guardian_dob, p_guardian_document_path, p_recent_photo_path);
  if v_needs_back then
    update public.identity_verifications set identity_document_back_path = p_document_back_path where id = v_id;
  end if;
  return v_id;
end $$;
revoke all on function public.submit_identity_verification_v84(date,text,text,text,text,text,date,text,text) from public, anon;
grant execute on function public.submit_identity_verification_v84(date,text,text,text,text,text,date,text,text) to authenticated;

-- Suppression ciblée du dossier (version qui connaît le verso)
create or replace function public.admin_dossier_delete_v84(p_user uuid, p_kind text, p_id uuid, p_field text, p_reason text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v_old text; v_paths text[] := '{}'; n int := 0;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Motif obligatoire (3 caractères minimum)'; end if;
  if p_kind = 'kyc_file' then
    if p_field not in ('identity_document_path','identity_document_back_path','birth_certificate_path','guardian_document_path','recent_photo_path') then raise exception 'Champ inconnu'; end if;
    execute format('select %I from public.identity_verifications where id = $1 and user_id = $2', p_field) into v_old using p_id, p_user;
    if v_old is null then raise exception 'Fichier introuvable'; end if;
    execute format('update public.identity_verifications set %I = %s, updated_at = now() where id = $1 and user_id = $2', p_field,
                   case when p_field = 'recent_photo_path' then quote_literal('') else 'null' end) using p_id, p_user;
    v_paths := array[v_old];
  elsif p_kind = 'kyc_record' then
    select array_remove(array[identity_document_path, identity_document_back_path, birth_certificate_path, guardian_document_path, recent_photo_path], null) into v_paths
      from public.identity_verifications where id = p_id and user_id = p_user;
    delete from public.identity_verifications where id = p_id and user_id = p_user;
    get diagnostics n = row_count; if n = 0 then raise exception 'Dossier introuvable'; end if;
  elsif p_kind = 'address' then delete from public.addresses where id = p_id and user_id = p_user;
  elsif p_kind = 'ticket' then delete from public.support_tickets where id = p_id and user_id = p_user;
  elsif p_kind = 'review' then delete from public.reviews where id = p_id and reviewer_id = p_user;
  elsif p_kind = 'notification' then delete from public.notifications where id = p_id and user_id = p_user;
  else raise exception 'Type d''élément non supporté'; end if;
  insert into public.admin_audit_logs(actor, action, resource, resource_id, reason)
    values (auth.uid(), 'dossier_delete_' || p_kind, 'user', p_user, left(p_reason, 200) || ' [' || coalesce(p_id::text, '') || ']');
  return jsonb_build_object('deleted', true, 'kind', p_kind, 'storage_paths', to_jsonb(v_paths));
exception when foreign_key_violation then
  raise exception 'Suppression impossible : cet élément est encore référencé ailleurs (historique).';
end $$;
revoke all on function public.admin_dossier_delete_v84(uuid, text, uuid, text, text) from public, anon;
grant execute on function public.admin_dossier_delete_v84(uuid, text, uuid, text, text) to authenticated;


-- ===== 3. NOMS UNIQUES + SUGGESTIONS =====
create or replace function public._name_norm(p text) returns text language sql immutable as $$
  select lower(regexp_replace(btrim(coalesce(p, '')), '\s+', ' ', 'g')) $$;

-- Les doublons existants gardent leur nom pour le plus ancien compte ; les suivants reçoivent leur numéro HT.
do $$
begin
  update public.profiles p set display_name = btrim(p.display_name) || ' ' || p.user_number::text
  from (select id, row_number() over (partition by public._name_norm(display_name) order by created_at, id) rn
        from public.profiles where btrim(coalesce(display_name,'')) <> '') d
  where d.id = p.id and d.rn > 1;
exception when others then
  raise notice 'Dédoublonnage des noms ignoré : %', sqlerrm;
end $$;

create unique index if not exists profiles_display_name_unique_v84
  on public.profiles (public._name_norm(display_name)) where btrim(coalesce(display_name,'')) <> '';

create or replace function public._guard_display_name_v84() returns trigger language plpgsql security definer set search_path = public as $$
declare v_taken boolean; v_exists boolean;
begin
  if btrim(coalesce(new.display_name, '')) = '' then return new; end if;
  if tg_op = 'UPDATE' and public._name_norm(new.display_name) = public._name_norm(old.display_name) then return new; end if;
  select exists (select 1 from public.profiles x where x.id <> new.id and public._name_norm(x.display_name) = public._name_norm(new.display_name)) into v_taken;
  if not v_taken then return new; end if;
  select exists (select 1 from public.profiles x where x.id = new.id) into v_exists;
  if tg_op = 'INSERT' and not v_exists then
    -- Création automatique du profil à l'inscription : on ne bloque jamais l'inscription, on ajoute le numéro HT.
    new.display_name := btrim(new.display_name) || ' ' || new.user_number::text;
    return new;
  end if;
  raise exception 'display_name_taken';
end $$;
drop trigger if exists profiles_display_name_guard_v84 on public.profiles;
create trigger profiles_display_name_guard_v84 before insert or update of display_name on public.profiles
  for each row execute function public._guard_display_name_v84();

create or replace function public._name_suggestions(p_name text, p_kind text) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare base text := regexp_replace(btrim(coalesce(p_name,'')), '\s+', ' ', 'g'); cand text[]; c text; out jsonb := '[]'::jsonb; n int := 0; ok boolean;
begin
  if char_length(base) < 2 then return out; end if;
  cand := array[base || ' 2', base || ' HT', base || ' ' || to_char(now(), 'YYYY'), base || ' Officiel', base || ' ' || (10 + floor(random()*89))::int,
                base || ' ' || (100 + floor(random()*899))::int, base || ' Haiti', 'Chez ' || base];
  foreach c in array cand loop
    exit when n >= 4;
    if p_kind = 'shop' then
      ok := not exists (select 1 from public.shops s where s.status <> 'closed' and public._name_norm(s.name) = public._name_norm(c));
    else
      ok := not exists (select 1 from public.profiles x where public._name_norm(x.display_name) = public._name_norm(c));
    end if;
    if ok and char_length(c) <= 80 then out := out || to_jsonb(c); n := n + 1; end if;
  end loop;
  return out;
end $$;
revoke all on function public._name_suggestions(text, text) from public, anon, authenticated;

-- Disponibilité d'un nom d'utilisateur : appelable AVANT inscription (anon) pour proposer d'autres noms.
create or replace function public.display_name_available_v84(p_name text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v text := regexp_replace(btrim(coalesce(p_name,'')), '\s+', ' ', 'g'); free boolean;
begin
  if char_length(v) < 2 or char_length(v) > 80 then return jsonb_build_object('available', false, 'reason', 'length', 'name', v, 'suggestions', '[]'::jsonb); end if;
  free := not exists (select 1 from public.profiles x where public._name_norm(x.display_name) = public._name_norm(v) and x.id is distinct from auth.uid());
  return jsonb_build_object('available', free, 'reason', case when free then 'ok' else 'taken' end, 'name', v,
                            'suggestions', case when free then '[]'::jsonb else public._name_suggestions(v, 'user') end);
end $$;
revoke all on function public.display_name_available_v84(text) from public;
grant execute on function public.display_name_available_v84(text) to anon, authenticated;

create or replace function public.shop_name_available_v68(p_name text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_name text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g'); free boolean;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    return jsonb_build_object('available', false, 'reason', 'length', 'name', v_name, 'suggestions', '[]'::jsonb);
  end if;
  free := not exists (select 1 from public.shops s where s.status <> 'closed' and public._name_norm(s.name) = public._name_norm(v_name));
  return jsonb_build_object('available', free, 'reason', case when free then 'ok' else 'taken' end, 'name', v_name,
                            'suggestions', case when free then '[]'::jsonb else public._name_suggestions(v_name, 'shop') end);
end $$;
revoke all on function public.shop_name_available_v68(text) from public, anon;
grant execute on function public.shop_name_available_v68(text) to authenticated;

-- ===== 4. FRAIS D'ENVOI D'ARGENT =====
insert into public.platform_settings(key, value) values ('p2p_fee_bps','0'), ('p2p_fee_min_htg_minor','0'), ('p2p_fee_min_usd_minor','0')
on conflict (key) do nothing;

create or replace function public.p2p_fee_info() returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'bps', coalesce((select nullif(value,'')::int from public.platform_settings where key='p2p_fee_bps'), 0),
    'min_htg_minor', coalesce((select nullif(value,'')::bigint from public.platform_settings where key='p2p_fee_min_htg_minor'), 0),
    'min_usd_minor', coalesce((select nullif(value,'')::bigint from public.platform_settings where key='p2p_fee_min_usd_minor'), 0)) $$;
revoke all on function public.p2p_fee_info() from public, anon;
grant execute on function public.p2p_fee_info() to authenticated;

create or replace function public.wallet_transfer(p_to uuid, p_currency text, p_amount_minor bigint, p_request uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); a_from uuid; a_to uuid; bal bigint; v_min bigint := 100; v_fee_bps bigint := 0; v_fee_min bigint := 0; v_fee bigint := 0; v_limit bigint; v_sent bigint;
        ref_out text; ref_in text; v_from_name text; v_to_name text; v_kyc text; v_note text; v_amount_txt text;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if p_request is null then raise exception 'Identifiant de demande manquant'; end if;
  if p_to is null or p_to = uid then raise exception 'Destinataire invalide'; end if;
  if p_currency is null or p_currency not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  if p_amount_minor is null or p_amount_minor < v_min then raise exception 'Montant minimum : 1 %', p_currency; end if;
  if not exists (select 1 from public.profiles where id = p_to and coalesce(account_status,'active') = 'active' and not coalesce(suspended,false)) then
    raise exception 'Le destinataire ne peut pas recevoir d''argent';
  end if;
  if exists (select 1 from public.profiles where id = uid and (coalesce(account_status,'active') <> 'active' or coalesce(suspended,false))) then
    raise exception 'Votre compte ne peut pas envoyer d''argent';
  end if;
  select coalesce(value,'0') into v_kyc from public.platform_settings where key = 'p2p_requires_kyc';
  if v_kyc = '1' and not exists (select 1 from public.identity_verifications v where v.user_id = uid and v.status = 'approved') then
    raise exception 'Vérification d''identité requise pour envoyer de l''argent';
  end if;
  ref_out := 'P2P:' || p_request::text || ':OUT'; ref_in := 'P2P:' || p_request::text || ':IN';
  if exists (select 1 from public.wallet_transactions where reference = ref_out and user_id = uid) then
    return jsonb_build_object('status','already_done');
  end if;
  begin
    v_limit := coalesce((select nullif(value,'')::bigint from public.platform_settings where key = case when p_currency = 'HTG' then 'p2p_daily_limit_htg_minor' else 'p2p_daily_limit_usd_minor' end), 0);
  exception when others then v_limit := 0; end;
  select coalesce(sum(amount_minor), 0) into v_sent from public.wallet_transactions
   where user_id = uid and currency = p_currency and kind = 'purchase' and status = 'successful'
     and metadata->>'purpose' = 'p2p_transfer' and created_at > now() - interval '24 hours';
  if v_limit > 0 and v_sent + p_amount_minor > v_limit then
    raise exception 'Limite quotidienne de transfert atteinte (% %)', (v_limit / 100), p_currency;
  end if;
  insert into public.wallet_accounts(user_id, currency) values (uid, p_currency) on conflict (user_id, currency) do nothing;
  insert into public.wallet_accounts(user_id, currency) values (p_to, p_currency) on conflict (user_id, currency) do nothing;
  select id into a_from from public.wallet_accounts where user_id = uid and currency = p_currency;
  select id into a_to from public.wallet_accounts where user_id = p_to and currency = p_currency;
  -- Verrou toujours dans le même ordre pour éviter les blocages croisés entre deux envois simultanés.
  perform 1 from public.wallet_accounts where id in (a_from, a_to) order by id for update;
  begin v_fee_bps := coalesce((select nullif(value,'')::bigint from public.platform_settings where key = 'p2p_fee_bps'), 0); exception when others then v_fee_bps := 0; end;
  begin v_fee_min := coalesce((select nullif(value,'')::bigint from public.platform_settings where key = case when p_currency = 'HTG' then 'p2p_fee_min_htg_minor' else 'p2p_fee_min_usd_minor' end), 0); exception when others then v_fee_min := 0; end;
  if v_fee_bps > 0 or v_fee_min > 0 then v_fee := greatest(v_fee_min, ceil(p_amount_minor::numeric * v_fee_bps / 10000)::bigint); end if;
  bal := public._wallet_balance_minor(a_from);
  if bal < p_amount_minor + v_fee then raise exception 'Solde % insuffisant (frais de transfert inclus : % )', p_currency, to_char(v_fee / 100.0, 'FM999999990.00'); end if;
  v_note := nullif(left(trim(coalesce(p_note,'')), 140), '');
  select display_name into v_from_name from public.profiles where id = uid;
  select display_name into v_to_name from public.profiles where id = p_to;
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, fee_minor, currency, provider, metadata)
  values (a_from, uid, ref_out, 'purchase', 'successful', p_amount_minor, v_fee, p_currency, 'internal',
          jsonb_build_object('purpose','p2p_transfer','direction','out','counterparty',p_to,'counterparty_name',v_to_name,'note',v_note,'fee_minor',v_fee));
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_to, p_to, ref_in, 'adjustment', 'successful', p_amount_minor, p_currency, 'internal',
          jsonb_build_object('purpose','p2p_transfer','direction','in','counterparty',uid,'counterparty_name',v_from_name,'note',v_note));
  v_amount_txt := to_char(p_amount_minor / 100.0, 'FM999999990.00');
  begin
    insert into public.notifications(user_id, kind, title, body) values
      (p_to, 'wallet', 'Argent reçu', 'Vous avez reçu ' || v_amount_txt || ' ' || p_currency || ' de ' || coalesce(v_from_name, 'un utilisateur') || coalesce(' : ' || v_note, '') || '.'),
      (uid,  'wallet', 'Transfert envoyé', v_amount_txt || ' ' || p_currency || ' envoyés (frais ' || to_char(v_fee / 100.0, 'FM999999990.00') || ') à ' || coalesce(v_to_name, 'un utilisateur') || '.');
  exception when others then
    null; -- une notification ratée ne doit jamais annuler un transfert déjà valide
  end;
  return jsonb_build_object('status','done','to_name',v_to_name,'amount_minor',p_amount_minor,'fee_minor',v_fee,'currency',p_currency);
end $$;
revoke all on function public.wallet_transfer(uuid,text,bigint,uuid,text) from public, anon;
grant execute on function public.wallet_transfer(uuid,text,bigint,uuid,text) to authenticated;

-- Revenus de frais d'envoi (lecture admin) :
--   select currency, sum(fee_minor)/100.0 as frais from public.wallet_transactions
--   where metadata->>'purpose'='p2p_transfer' and metadata->>'direction'='out' and status='successful' group by currency;
