-- HAITIKET V91 — à appliquer APRÈS 0084. Idempotent.
-- 1. Minimum de conversion = l'équivalent de 1 USD (1 USD en USD ; en HTG : le montant qui donne au moins 1 USD au taux actuel).
-- 2. Administration : remplacer / ajouter les pièces KYC (appareil photo ou fichier) et corriger les informations du dossier.
-- 3. Ambiances saisonnières (thèmes, animations, musique, coupon affiché) activables depuis l'administration.

-- ===== 1. CONVERSION =====
create or replace function public.wallet_convert(p_from text, p_amount_minor bigint, p_request uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); q jsonb; a_from uuid; a_to uuid; v_to text; bal bigint; ref_out text; ref_in text; v_min bigint;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if p_request is null then raise exception 'Identifiant de demande manquant'; end if;
  if p_from not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  v_min := 100;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'Montant invalide'; end if;
  if p_from = 'USD' and p_amount_minor < v_min then raise exception 'Minimum de conversion : 1 USD'; end if;
  ref_out := 'CONV:' || p_request::text || ':OUT';
  ref_in := 'CONV:' || p_request::text || ':IN';
  if exists (select 1 from public.wallet_transactions where reference = ref_out and user_id = uid) then
    return jsonb_build_object('status', 'already_done');
  end if;
  q := public.wallet_conversion_quote(p_from, p_amount_minor);
  if p_from = 'HTG' and (q->>'to_minor')::bigint < v_min then
    raise exception 'Minimum de conversion : l’équivalent de 1 USD (environ % HTG au taux actuel)', ceil((q->>'rate')::numeric);
  end if;
  if (q->>'to_minor')::bigint < 1 then raise exception 'Montant trop faible pour être converti'; end if;
  v_to := q->>'to';
  insert into public.wallet_accounts(user_id, currency) values (uid, 'HTG') on conflict (user_id, currency) do nothing;
  insert into public.wallet_accounts(user_id, currency) values (uid, 'USD') on conflict (user_id, currency) do nothing;
  select id into a_from from public.wallet_accounts where user_id = uid and currency = p_from;
  select id into a_to from public.wallet_accounts where user_id = uid and currency = v_to;
  perform 1 from public.wallet_accounts where id in (a_from, a_to) order by id for update;
  bal := public._wallet_balance_minor(a_from);
  if bal < p_amount_minor then raise exception 'Solde % insuffisant', p_from; end if;
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_from, uid, ref_out, 'purchase', 'successful', p_amount_minor, p_from, 'internal',
          jsonb_build_object('purpose','currency_conversion','direction','out','to_currency',v_to,'rate',q->'rate','to_minor',(q->>'to_minor')::bigint,'fee_minor',(q->>'fee_minor')::bigint));
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_to, uid, ref_in, 'adjustment', 'successful', (q->>'to_minor')::bigint, v_to, 'internal',
          jsonb_build_object('purpose','currency_conversion','direction','in','from_currency',p_from,'from_minor',p_amount_minor,'rate',q->'rate'));
  begin
    insert into public.notifications(user_id, kind, title, body)
    values (uid, 'wallet', 'Conversion effectuée',
            to_char(p_amount_minor / 100.0, 'FM999999990.00') || ' ' || p_from || ' → ' || to_char((q->>'to_minor')::bigint / 100.0, 'FM999999990.00') || ' ' || v_to || ' (taux ' || (q->>'rate') || ')');
  exception when others then null; end;
  return q || jsonb_build_object('status', 'done');
end $$;
revoke all on function public.wallet_convert(text,bigint,uuid) from public, anon;
grant execute on function public.wallet_convert(text,bigint,uuid) to authenticated;

-- ===== 2. KYC : ÉDITION PAR L'ADMINISTRATION =====
drop policy if exists kyc_private_admin_insert_v91 on storage.objects;
create policy kyc_private_admin_insert_v91 on storage.objects for insert to authenticated
  with check (bucket_id = 'kyc-private' and public.admin_unlocked());
drop policy if exists kyc_private_admin_update_v91 on storage.objects;
create policy kyc_private_admin_update_v91 on storage.objects for update to authenticated
  using (bucket_id = 'kyc-private' and public.admin_unlocked())
  with check (bucket_id = 'kyc-private' and public.admin_unlocked());

create or replace function public.admin_kyc_update_v91(p_kyc uuid, p_fields jsonb, p_reason text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v public.identity_verifications; k text; val text; allowed text[] := array[
  'identity_document_path','identity_document_back_path','birth_certificate_path','guardian_document_path','recent_photo_path',
  'date_of_birth','identity_document_type','guardian_full_name','guardian_date_of_birth','status','review_note'];
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Motif obligatoire (3 caractères minimum)'; end if;
  select * into v from public.identity_verifications where id = p_kyc for update;
  if v.id is null then raise exception 'Dossier introuvable'; end if;
  if jsonb_typeof(p_fields) <> 'object' then raise exception 'Champs invalides'; end if;
  for k, val in select key, value #>> '{}' from jsonb_each(p_fields) loop
    if not (k = any(allowed)) then raise exception 'Champ non modifiable : %', k; end if;
    if k like '%\_path' escape '\' and val is not null and val <> '' and val not like v.user_id::text || '/%' then
      raise exception 'Chemin de fichier invalide pour ce dossier';
    end if;
    if k = 'recent_photo_path' and (val is null or val = '') then raise exception 'La photo récente est obligatoire'; end if;
    if k = 'identity_document_type' and val is not null and val not in ('cin_ninu','passport','drivers_license','birth_certificate','minor_guardian') then raise exception 'Type de pièce invalide'; end if;
    if k = 'status' and val not in ('pending','approved','rejected','needs_changes') then raise exception 'Statut invalide'; end if;
    execute format('update public.identity_verifications set %I = %s, updated_at = now() where id = $1', k,
                   case when val is null or val = '' then 'null' else quote_literal(val) || case when k in ('date_of_birth','guardian_date_of_birth') then '::date' else '' end end) using p_kyc;
  end loop;
  if p_fields ? 'date_of_birth' and nullif(p_fields->>'date_of_birth', '') is not null then
    update public.identity_verifications set age_at_submission = greatest(0, extract(year from age(created_at::date, date_of_birth))::int) where id = p_kyc;
  end if;
  insert into public.admin_audit_logs(actor, action, resource, resource_id, reason)
    values (auth.uid(), 'kyc_admin_update_v91', 'user', v.user_id, left(p_reason, 150) || ' | champs: ' || (select string_agg(key, ',') from jsonb_object_keys(p_fields) key));
  return jsonb_build_object('updated', true, 'kyc', p_kyc);
end $$;
revoke all on function public.admin_kyc_update_v91(uuid, jsonb, text) from public, anon;
grant execute on function public.admin_kyc_update_v91(uuid, jsonb, text) to authenticated;

-- ===== 3. AMBIANCES =====
insert into public.platform_settings(key, value) values ('ambiance_v91', '{"enabled":false}') on conflict (key) do nothing;

create or replace function public.current_ambiance_v91() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb; s timestamptz; e timestamptz;
begin
  begin
    select value::jsonb into v from public.platform_settings where key = 'ambiance_v91';
  exception when others then return null; end;
  if v is null or coalesce((v->>'enabled')::boolean, false) is not true then return null; end if;
  begin s := nullif(v->>'starts_at', '')::timestamptz; e := nullif(v->>'ends_at', '')::timestamptz; exception when others then s := null; e := null; end;
  if s is not null and now() < s then return null; end if;
  if e is not null and now() > e then return null; end if;
  return v;
end $$;
revoke all on function public.current_ambiance_v91() from public;
grant execute on function public.current_ambiance_v91() to anon, authenticated;

create or replace function public.admin_get_ambiance_v91() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  select value::jsonb into v from public.platform_settings where key = 'ambiance_v91';
  return coalesce(v, '{"enabled":false}'::jsonb);
end $$;
revoke all on function public.admin_get_ambiance_v91() from public, anon;
grant execute on function public.admin_get_ambiance_v91() to authenticated;

create or replace function public.admin_set_ambiance_v91(p_config jsonb) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if jsonb_typeof(p_config) <> 'object' or length(p_config::text) > 8000 then raise exception 'Configuration invalide'; end if;
  insert into public.platform_settings(key, value) values ('ambiance_v91', p_config::text)
    on conflict (key) do update set value = excluded.value;
  insert into public.admin_audit_logs(actor, action, resource, reason)
    values (auth.uid(), 'ambiance_set_v91', 'ambiance', left('theme=' || coalesce(p_config->>'theme','') || '; enabled=' || coalesce(p_config->>'enabled',''), 150));
  return p_config;
end $$;
revoke all on function public.admin_set_ambiance_v91(jsonb) from public, anon;
grant execute on function public.admin_set_ambiance_v91(jsonb) to authenticated;
