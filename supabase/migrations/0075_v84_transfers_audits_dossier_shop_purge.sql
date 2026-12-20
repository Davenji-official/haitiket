-- HAITIKET V84 — à appliquer APRÈS 0074. Idempotent (peut être rejoué sans danger).
-- Contenu :
--  1. Numéro d'utilisateur public (HT-100001…) pour retrouver un compte.
--  2. Recherche de destinataires avec suggestions (nom, numéro, téléphone, e-mail).
--  3. Transfert entre utilisateurs : minimum 1 HTG / 1 USD, messages d'erreur clairs.
--  4. Audits (portefeuilles, rapprochement V24, commercial V28, lancement V29) qui ne plantent plus :
--     chaque contrôle est isolé, une erreur SQL est signalée au lieu de faire échouer tout l'audit.
--  5. Dossier complet d'un utilisateur (fiche 360°) + suppression ciblée d'éléments.
--  6. Suppression définitive forcée d'une boutique de test (même avec historique), journalisée.

-- ============================================================================
-- 1. NUMÉRO D'UTILISATEUR
-- ============================================================================
create sequence if not exists public.profile_user_number_seq start 100001;
alter table public.profiles add column if not exists user_number bigint;
do $$ begin
  update public.profiles p set user_number = nextval('public.profile_user_number_seq')
  from (select id from public.profiles where user_number is null order by created_at, id) x
  where p.id = x.id and p.user_number is null;
end $$;
alter table public.profiles alter column user_number set default nextval('public.profile_user_number_seq');
create unique index if not exists profiles_user_number_uidx on public.profiles(user_number);

-- ============================================================================
-- 2. RECHERCHE DE DESTINATAIRES (suggestions pendant la frappe)
-- ============================================================================
create table if not exists public.wallet_recipient_lookups (user_id uuid not null, at timestamptz not null default now());
create index if not exists wallet_recipient_lookups_idx on public.wallet_recipient_lookups(user_id, at desc);
alter table public.wallet_recipient_lookups enable row level security;
revoke all on public.wallet_recipient_lookups from anon, authenticated;

drop function if exists public.search_wallet_recipients(text);
create or replace function public.search_wallet_recipients(p_query text)
returns table(id uuid, name text, user_number bigint, phone_hint text, avatar_url text)
language plpgsql security definer set search_path = public as $$
declare q text := trim(coalesce(p_query, '')); digits text; v_num bigint; v_like text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if length(q) < 3 then return; end if;
  if (select count(*) from public.wallet_recipient_lookups l where l.user_id = auth.uid() and l.at > now() - interval '10 minutes') >= 120 then
    raise exception 'Trop de recherches : réessayez dans quelques minutes';
  end if;
  insert into public.wallet_recipient_lookups(user_id) values (auth.uid());
  digits := regexp_replace(q, '[^0-9]', '', 'g');
  v_num := case when length(digits) between 5 and 12 and q ~* '^(ht)?[ -]?[0-9]+$' then digits::bigint else null end;
  v_like := '%' || replace(replace(replace(lower(q), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return query
  select p.id,
         coalesce(nullif(trim(p.display_name), ''), 'Utilisateur HAITIKET')::text,
         p.user_number,
         case when length(regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g')) >= 4
              then '••••' || right(regexp_replace(p.phone, '[^0-9]', '', 'g'), 3) else null end,
         p.avatar_url
  from public.profiles p
  left join auth.users u on u.id = p.id
  where p.id <> auth.uid()
    and coalesce(p.account_status, 'active') = 'active' and not coalesce(p.suspended, false)
    and (
      (length(q) >= 3 and lower(coalesce(p.display_name, '')) like v_like escape '\')
      or (v_num is not null and p.user_number = v_num)
      or (position('@' in q) > 0 and lower(u.email) = lower(q))
      or (length(digits) >= 8 and right(regexp_replace(coalesce(p.phone, ''), '[^0-9]', '', 'g'), 8) = right(digits, 8))
    )
  order by (lower(coalesce(p.display_name, '')) = lower(q)) desc, p.display_name nulls last
  limit 8;
end $$;
revoke all on function public.search_wallet_recipients(text) from public, anon;
grant execute on function public.search_wallet_recipients(text) to authenticated;

-- ============================================================================
-- 3. TRANSFERT ENTRE UTILISATEURS — minimum 1 HTG / 1 USD
-- ============================================================================
create or replace function public.wallet_transfer(p_to uuid, p_currency text, p_amount_minor bigint, p_request uuid, p_note text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); a_from uuid; a_to uuid; bal bigint; v_min bigint := 100; v_limit bigint; v_sent bigint;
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
  bal := public._wallet_balance_minor(a_from);
  if bal < p_amount_minor then raise exception 'Solde % insuffisant', p_currency; end if;
  v_note := nullif(left(trim(coalesce(p_note,'')), 140), '');
  select display_name into v_from_name from public.profiles where id = uid;
  select display_name into v_to_name from public.profiles where id = p_to;
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_from, uid, ref_out, 'purchase', 'successful', p_amount_minor, p_currency, 'internal',
          jsonb_build_object('purpose','p2p_transfer','direction','out','counterparty',p_to,'counterparty_name',v_to_name,'note',v_note));
  insert into public.wallet_transactions(account_id, user_id, reference, kind, status, amount_minor, currency, provider, metadata)
  values (a_to, p_to, ref_in, 'adjustment', 'successful', p_amount_minor, p_currency, 'internal',
          jsonb_build_object('purpose','p2p_transfer','direction','in','counterparty',uid,'counterparty_name',v_from_name,'note',v_note));
  v_amount_txt := to_char(p_amount_minor / 100.0, 'FM999999990.00');
  begin
    insert into public.notifications(user_id, kind, title, body) values
      (p_to, 'wallet', 'Argent reçu', 'Vous avez reçu ' || v_amount_txt || ' ' || p_currency || ' de ' || coalesce(v_from_name, 'un utilisateur') || coalesce(' : ' || v_note, '') || '.'),
      (uid,  'wallet', 'Transfert envoyé', v_amount_txt || ' ' || p_currency || ' envoyés à ' || coalesce(v_to_name, 'un utilisateur') || '.');
  exception when others then
    null; -- une notification ratée ne doit jamais annuler un transfert déjà valide
  end;
  return jsonb_build_object('status','done','to_name',v_to_name,'amount_minor',p_amount_minor,'currency',p_currency);
end $$;
revoke all on function public.wallet_transfer(uuid,text,bigint,uuid,text) from public, anon;
grant execute on function public.wallet_transfer(uuid,text,bigint,uuid,text) to authenticated;

-- ============================================================================
-- 4. AUDITS RÉSILIENTS
-- ============================================================================
-- Exécute un comptage ; en cas d'erreur SQL (table/colonne absente…) renvoie 0 et mémorise l'erreur
-- dans une variable de session locale à la transaction, relue en fin d'audit.
create or replace function public._audit_cnt(p_label text, p_sql text) returns bigint
language plpgsql security definer set search_path = public as $$
declare n bigint;
begin
  execute p_sql into n;
  return coalesce(n, 0);
exception when others then
  perform set_config('haitiket.audit_errs',
    coalesce(nullif(current_setting('haitiket.audit_errs', true), ''), '') || p_label || ' [' || replace(sqlerrm, '|', '/') || ']|', true);
  return 0;
end $$;
revoke all on function public._audit_cnt(text, text) from public, anon, authenticated;

create or replace function public._audit_errs_take() returns jsonb
language plpgsql security definer set search_path = public as $$
declare s text := coalesce(current_setting('haitiket.audit_errs', true), ''); r jsonb;
begin
  select coalesce(jsonb_agg(x), '[]'::jsonb) into r from unnest(string_to_array(trim(both '|' from s), '|')) x where x <> '';
  perform set_config('haitiket.audit_errs', '', true);
  return r;
end $$;
revoke all on function public._audit_errs_take() from public, anon, authenticated;

create or replace function public._audit_record(p_summary jsonb, p_issues bigint, p_warnings bigint, p_action text, p_resource text) returns uuid
language plpgsql security definer set search_path = public as $$
declare run_id uuid;
begin
  begin
    insert into public.finance_audit_runs(actor, summary, status)
    values (auth.uid(), p_summary, case when p_issues = 0 then 'clean' else 'issues_found' end) returning id into run_id;
  exception when others then run_id := null; end;
  begin
    insert into public.admin_audit_logs(actor, action, resource, resource_id, reason)
    values (auth.uid(), p_action, p_resource, run_id, 'read-only; issues=' || p_issues::text || '; warnings=' || p_warnings::text);
  exception when others then null; end;
  return run_id;
end $$;
revoke all on function public._audit_record(jsonb, bigint, bigint, text, text) from public, anon, authenticated;

-- 4a. Audit des portefeuilles (V21)
create or replace function public.run_wallet_integrity_audit_v21() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; v_issues bigint; v_warn bigint; errs jsonb; run_id uuid;
        c_mismatch bigint; c_nodebit bigint; c_orphan bigint; c_neg bigint; c_seller bigint; c_courier bigint; c_disp bigint; c_ref bigint; c_rev bigint; c_pend bigint;
begin
  if auth.uid() is null or not public.admin_unlocked() then raise exception 'Accès refusé : déverrouillez la console administrateur'; end if;
  perform set_config('haitiket.audit_errs', '', true);
  c_mismatch := public._audit_cnt('wallet_account_currency_mismatches', $q$select count(*) from public.wallet_transactions t join public.wallet_accounts a on a.id=t.account_id where t.user_id<>a.user_id or t.currency<>a.currency$q$);
  c_nodebit := public._audit_cnt('successful_internal_orders_without_debit', $q$select count(*) from public.orders o where o.status not in ('PENDING_PAYMENT','PAYMENT_PROCESSING','CANCELLED','REFUNDED','RESERVED')
      and not exists (select 1 from public.payment_attempts pa where pa.order_id=o.id and pa.status='successful')
      and not exists (select 1 from public.wallet_transactions t where t.reference='ORDER:'||o.id::text and t.user_id=o.customer_id and t.kind='purchase' and t.status='successful' and t.amount_minor=o.total_minor and t.currency=o.currency)$q$);
  c_orphan := public._audit_cnt('order_debits_without_matching_order', $q$select count(*) from public.wallet_transactions t where t.reference like 'ORDER:%' and t.kind='purchase' and t.status='successful'
      and not exists (select 1 from public.orders o where t.reference='ORDER:'||o.id::text and o.customer_id=t.user_id and o.total_minor=t.amount_minor and o.currency=t.currency)$q$);
  c_neg := public._audit_cnt('negative_wallet_balances', $q$select count(*) from (select a.id, coalesce(sum(case when t.status='successful' then case when t.kind in ('withdrawal','purchase','subscription_fee') then -t.amount_minor-t.fee_minor else t.amount_minor-t.fee_minor end else 0 end),0) bal
      from public.wallet_accounts a left join public.wallet_transactions t on t.account_id=a.id group by a.id) b where b.bal<0$q$);
  c_seller := public._audit_cnt('seller_earnings_pending_after_resolved_delivery', $q$select count(*) from public.wallet_transactions t join public.orders o on t.reference='SELLER_ORDER:'||o.id::text
      where t.kind='seller_credit' and t.status='pending' and o.status in ('DELIVERED','COMPLETED')
        and not exists (select 1 from public.order_disputes d where d.order_id=o.id and d.status='open')
        and not exists (select 1 from public.order_disputes d where d.order_id=o.id and d.status='resolved_refund')$q$);
  c_courier := public._audit_cnt('courier_credits_missing_after_delivery', $q$select count(*) from public.orders o join public.delivery_jobs j on j.order_id=o.id and j.status='delivered'
      where o.status in ('DELIVERED','COMPLETED') and j.courier_id is not null and j.pay_minor>0
        and not exists (select 1 from public.wallet_transactions t where t.reference='COURIER_ORDER:'||o.id::text and t.user_id=j.courier_id and t.kind='courier_credit' and t.currency=j.currency and t.amount_minor=j.pay_minor and t.status in ('successful','pending'))$q$);
  c_disp := public._audit_cnt('open_disputes', $q$select count(*) from public.order_disputes where status='open'$q$);
  c_ref := public._audit_cnt('refunds_waiting_manual_execution', $q$select count(*) from public.refund_requests where status='to_execute'$q$);
  c_rev := public._audit_cnt('wallet_transactions_review', $q$select count(*) from public.wallet_transactions where status='review'$q$);
  c_pend := public._audit_cnt('wallet_transactions_pending_over_30m', $q$select count(*) from public.wallet_transactions where status in ('pending','processing') and created_at < now()-interval '30 minutes'$q$);
  errs := public._audit_errs_take();
  v_issues := c_mismatch + c_nodebit + c_orphan + c_neg + c_seller + c_courier + c_rev;
  v_warn := c_disp + c_ref + c_pend;
  r := jsonb_build_object('generated_at', now(),
    'wallet_account_currency_mismatches', c_mismatch, 'successful_internal_orders_without_debit', c_nodebit,
    'order_debits_without_matching_order', c_orphan, 'negative_wallet_balances', c_neg,
    'seller_earnings_pending_after_resolved_delivery', c_seller, 'courier_credits_missing_after_delivery', c_courier,
    'open_disputes', c_disp, 'refunds_waiting_manual_execution', c_ref, 'wallet_transactions_review', c_rev,
    'wallet_transactions_pending_over_30m', c_pend, 'check_errors', errs, 'mutations_performed', false);
  run_id := public._audit_record(r, v_issues, v_warn, 'wallet_integrity_audit_v21', 'finance_audit');
  return r || jsonb_build_object('audit_run_id', run_id, 'issue_count', v_issues, 'warning_count', v_warn,
    'status', case when v_issues > 0 then 'issues_found' when v_warn > 0 or jsonb_array_length(errs) > 0 then 'warnings' else 'clean' end);
end $$;
revoke all on function public.run_wallet_integrity_audit_v21() from public, anon;
grant execute on function public.run_wallet_integrity_audit_v21() to authenticated;

-- 4b. Rapprochement financier (V24)
create or replace function public.run_financial_reconciliation_v24() returns jsonb
language plpgsql security definer set search_path = public as $$
declare report jsonb; wallets jsonb := '[]'::jsonb; prov jsonb := '[]'::jsonb; errs jsonb; run_id uuid; v_issues bigint; v_warn bigint;
        c1 bigint; c2 bigint; c3 bigint; c4 bigint; c5 bigint; c6 bigint; c7 bigint; l1 bigint; l2 bigint; l3 bigint; rf1 bigint; rf2 bigint; rf3 bigint;
begin
  if auth.uid() is null or not public.admin_unlocked() then raise exception 'Accès refusé : déverrouillez la console administrateur'; end if;
  perform set_config('haitiket.audit_errs', '', true);
  begin
    select coalesce(jsonb_agg(jsonb_build_object('currency', x.currency, 'successful_topups_minor', x.tp, 'successful_purchases_minor', x.pu,
             'successful_withdrawals_minor', x.wd, 'successful_refunds_minor', x.rf, 'pending_or_processing_count', x.pc, 'review_count', x.rc) order by x.currency), '[]'::jsonb)
      into wallets
    from (select a.currency,
            coalesce(sum(t.amount_minor) filter (where t.kind='topup' and t.status='successful'),0) tp,
            coalesce(sum(t.amount_minor) filter (where t.kind='purchase' and t.status='successful'),0) pu,
            coalesce(sum(t.amount_minor) filter (where t.kind='withdrawal' and t.status='successful'),0) wd,
            coalesce(sum(t.amount_minor) filter (where t.kind='refund' and t.status='successful'),0) rf,
            count(t.id) filter (where t.status in ('pending','processing')) pc,
            count(t.id) filter (where t.status='review') rc
          from public.wallet_accounts a left join public.wallet_transactions t on t.account_id=a.id group by a.currency) x;
  exception when others then perform set_config('haitiket.audit_errs', 'wallet_by_currency [' || sqlerrm || ']|', true); end;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('provider', p.provider, 'status', p.status, 'count', p.n, 'amount_minor', p.s) order by p.provider, p.status), '[]'::jsonb)
      into prov from (select provider, status, count(*) n, coalesce(sum(amount_minor),0) s from public.wallet_transactions group by provider, status) p;
  exception when others then perform set_config('haitiket.audit_errs', coalesce(current_setting('haitiket.audit_errs', true),'') || 'wallet_provider_status [' || sqlerrm || ']|', true); end;
  c1 := public._audit_cnt('wallet_account_currency_mismatch', $q$select count(*) from public.wallet_transactions t join public.wallet_accounts a on a.id=t.account_id where t.user_id<>a.user_id or t.currency<>a.currency$q$);
  c2 := public._audit_cnt('duplicate_provider_transaction_ids', $q$select count(*) from (select provider, provider_transaction_id from public.wallet_transactions where provider_transaction_id is not null group by provider, provider_transaction_id having count(*)>1) d$q$);
  c3 := public._audit_cnt('successful_topups_missing_provider_id', $q$select count(*) from public.wallet_transactions where kind='topup' and provider='plopplop' and status='successful' and coalesce(provider_transaction_id,'')=''$q$);
  c4 := public._audit_cnt('negative_wallet_accounts', $q$select count(*) from (select a.id, coalesce(sum(case when t.status='successful' then case when t.kind in ('purchase','subscription_fee','withdrawal') then -t.amount_minor-t.fee_minor else t.amount_minor-t.fee_minor end else 0 end),0) bal from public.wallet_accounts a left join public.wallet_transactions t on t.account_id=a.id group by a.id) b where bal<0$q$);
  c5 := public._audit_cnt('review_transactions', $q$select count(*) from public.wallet_transactions where status='review'$q$);
  c6 := public._audit_cnt('open_disputes', $q$select count(*) from public.order_disputes where status='open'$q$);
  c7 := public._audit_cnt('pending_over_30_minutes', $q$select count(*) from public.wallet_transactions where status in ('pending','processing') and created_at<now()-interval '30 minutes'$q$);
  l1 := public._audit_cnt('legacy_attempts_successful', $q$select count(*) from public.payment_attempts where status='successful'$q$);
  l2 := public._audit_cnt('legacy_attempts_pending', $q$select count(*) from public.payment_attempts where status in ('created','pending')$q$);
  l3 := public._audit_cnt('legacy_attempts_refund_required', $q$select count(*) from public.payment_attempts where status='refund_required'$q$);
  rf1 := public._audit_cnt('refunds_waiting', $q$select count(*) from public.refund_requests where status='to_execute'$q$);
  rf2 := public._audit_cnt('refunds_executed', $q$select count(*) from public.refund_requests where status='executed'$q$);
  rf3 := public._audit_cnt('refunds_failed', $q$select count(*) from public.refund_requests where status='failed'$q$);
  errs := public._audit_errs_take();
  v_issues := c1 + c2 + c3 + c4 + c5;
  v_warn := c6 + c7 + rf1 + rf3 + l2 + l3;
  report := jsonb_build_object('generated_at', now(), 'wallet_by_currency', wallets, 'wallet_provider_status', prov,
    'legacy_external_payment_attempts', jsonb_build_object('successful_count', l1, 'pending_count', l2, 'refund_required_count', l3, 'legacy_provider_names', '[]'::jsonb),
    'refunds', jsonb_build_object('waiting_execution', rf1, 'executed', rf2, 'failed', rf3),
    'checks', jsonb_build_object('wallet_account_currency_mismatch', c1, 'duplicate_provider_transaction_ids', c2, 'successful_topups_missing_provider_id', c3,
       'negative_wallet_accounts', c4, 'open_disputes', c6, 'pending_over_30_minutes', c7, 'review_transactions', c5),
    'check_errors', errs, 'mutations_performed', false);
  run_id := public._audit_record(report, v_issues, v_warn, 'financial_reconciliation_v24', 'finance_audit');
  return report || jsonb_build_object('audit_run_id', run_id, 'issue_count', v_issues, 'warning_count', v_warn,
    'status', case when v_issues > 0 then 'issues_found' when v_warn > 0 or jsonb_array_length(errs) > 0 then 'warnings' else 'clean' end);
end $$;
revoke all on function public.run_financial_reconciliation_v24() from public, anon;
grant execute on function public.run_financial_reconciliation_v24() to authenticated;

-- 4c. Audit commercial boutiques & Bazar (V28)
create or replace function public.run_commercial_flow_audit_v28() returns jsonb
language plpgsql security definer set search_path = public as $$
declare report jsonb; errs jsonb; run_id uuid; v_issues bigint; v_warn bigint; settings jsonb := '{}'::jsonb;
        b_active bigint; b_expired bigint; b_noexp bigint; b_old bigint; s_total bigint; s_active bigint; s_expired bigint; s_nofee bigint; w_baz bigint; w_shop bigint; w_dup bigint;
begin
  if auth.uid() is null or not public.admin_unlocked() then raise exception 'Accès refusé : déverrouillez la console administrateur'; end if;
  perform set_config('haitiket.audit_errs', '', true);
  begin
    select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) into settings from public.platform_settings where key in ('bazar_fee_usd','shop_fee_usd','shop_fee_yearly_usd','enforce_shop_plan');
  exception when others then perform set_config('haitiket.audit_errs', 'settings [' || sqlerrm || ']|', true); end;
  b_active := public._audit_cnt('bazar_published_active', $q$select count(*) from public.products where source='bazar' and status='published' and paid_until>now()$q$);
  b_expired := public._audit_cnt('bazar_published_expired', $q$select count(*) from public.products where source='bazar' and status='published' and (paid_until is null or paid_until<=now())$q$);
  b_noexp := public._audit_cnt('bazar_published_missing_expiry', $q$select count(*) from public.products where source='bazar' and status='published' and paid_until is null$q$);
  b_old := public._audit_cnt('bazar_expired_pending_removal', $q$select count(*) from public.products where source='bazar' and status in ('published','paused','draft') and paid_until<now()-interval '30 days'$q$);
  s_total := public._audit_cnt('shops_pro_total', $q$select count(*) from public.shops where kind='pro'$q$);
  s_active := public._audit_cnt('shops_pro_active_plan', $q$select count(*) from public.shops where kind='pro' and plan_paid_until>now()$q$);
  s_expired := public._audit_cnt('shops_pro_expired_plan', $q$select count(*) from public.shops where kind='pro' and status='active' and (plan_paid_until is null or plan_paid_until<=now())$q$);
  s_nofee := public._audit_cnt('active_plan_without_matching_wallet_fee', $q$select count(*) from public.shops s where s.kind='pro' and s.plan_paid_until>now() and not exists (select 1 from public.wallet_transactions t where t.user_id=s.owner_id and t.kind='subscription_fee' and t.status='successful' and t.metadata->>'shop_id'=s.id::text)$q$);
  w_baz := public._audit_cnt('wallet_bazar_fees', $q$select count(*) from public.wallet_transactions where kind='purchase' and status='successful' and metadata->>'purpose'='bazar_listing'$q$);
  w_shop := public._audit_cnt('wallet_shop_fees', $q$select count(*) from public.wallet_transactions where kind='subscription_fee' and status='successful'$q$);
  w_dup := public._audit_cnt('duplicate_references', $q$select count(*) from (select reference from public.wallet_transactions where metadata->>'purpose' in ('bazar_listing','shop_plan') group by reference having count(*)>1) d$q$);
  errs := public._audit_errs_take();
  -- Une annonce Bazar expirée encore « publiée » est une vraie anomalie ; un abonnement boutique expiré est un simple avertissement.
  v_issues := b_expired + w_dup + case when coalesce(settings->>'shop_fee_yearly_usd','') = '' then 1 else 0 end;
  v_warn := b_old + s_expired + s_nofee;
  report := jsonb_build_object('generated_at', now(), 'settings', settings,
    'bazar', jsonb_build_object('published_active', b_active, 'published_expired', b_expired, 'published_missing_expiry', b_noexp, 'expired_pending_removal', b_old),
    'shops', jsonb_build_object('professional_total', s_total, 'professional_active_plan', s_active, 'professional_expired_plan', s_expired, 'active_plan_without_matching_wallet_fee', s_nofee),
    'wallet_commercial_transactions', jsonb_build_object('successful_bazar_fees', w_baz, 'successful_shop_fees', w_shop, 'duplicate_references', w_dup),
    'check_errors', errs, 'mutations_performed', false);
  run_id := public._audit_record(report, v_issues, v_warn, 'commercial_flow_audit_v28', 'commercial_audit');
  return report || jsonb_build_object('audit_run_id', run_id, 'issue_count', v_issues, 'warning_count', v_warn,
    'status', case when v_issues > 0 then 'issues_found' when v_warn > 0 or jsonb_array_length(errs) > 0 then 'warnings' else 'clean' end);
end $$;
revoke all on function public.run_commercial_flow_audit_v28() from public, anon;
grant execute on function public.run_commercial_flow_audit_v28() to authenticated;

-- 4d. Préparation au lancement (V29) : chaque sous-audit est isolé
create or replace function public.run_launch_readiness_audit_v29() returns jsonb
language plpgsql security definer set search_path = public as $$
declare f jsonb; g jsonb; d jsonb; c jsonb; w jsonb; issues bigint := 0; warns bigint := 0; failed jsonb := '[]'::jsonb; st text; report jsonb;
begin
  if auth.uid() is null or not public.admin_unlocked() then raise exception 'Accès refusé : déverrouillez la console administrateur'; end if;
  begin f := public.run_financial_reconciliation_v24(); exception when others then f := jsonb_build_object('status','error','error',sqlerrm); failed := failed || to_jsonb('financial_reconciliation_v24: ' || sqlerrm); end;
  begin g := public.run_financial_guard_audit_v26(); exception when others then g := jsonb_build_object('status','error','error',sqlerrm); failed := failed || to_jsonb('financial_guards_v26: ' || sqlerrm); end;
  begin d := public.run_delivery_flow_audit_v27(); exception when others then d := jsonb_build_object('status','error','error',sqlerrm); failed := failed || to_jsonb('delivery_v27: ' || sqlerrm); end;
  begin c := public.run_commercial_flow_audit_v28(); exception when others then c := jsonb_build_object('status','error','error',sqlerrm); failed := failed || to_jsonb('commercial_v28: ' || sqlerrm); end;
  begin w := public.run_wallet_integrity_audit_v21(); exception when others then w := jsonb_build_object('status','error','error',sqlerrm); failed := failed || to_jsonb('wallet_v21: ' || sqlerrm); end;
  issues := coalesce((f->>'issue_count')::bigint,0) + coalesce((g->>'issue_count')::bigint,0) + coalesce((d->>'issue_count')::bigint,0) + coalesce((c->>'issue_count')::bigint,0) + coalesce((w->>'issue_count')::bigint,0);
  warns := coalesce((f->>'warning_count')::bigint,0) + coalesce((g->>'warning_count')::bigint,0) + coalesce((d->>'warning_count')::bigint,0) + coalesce((c->>'warning_count')::bigint,0) + coalesce((w->>'warning_count')::bigint,0) + jsonb_array_length(failed);
  st := case when issues > 0 then 'issues_found' when warns > 0 then 'warnings' else 'clean' end;
  report := jsonb_build_object('generated_at', now(), 'status', st, 'issue_count', issues, 'warning_count', warns,
    'financial_reconciliation_v24', f, 'financial_guards_v26', g, 'delivery_v27', d, 'commercial_v28', c, 'wallet_integrity_v21', w,
    'audit_failures', failed, 'business_data_mutations_performed', false, 'production_certified', false,
    'note', 'Rapport agrégé. « clean » signifie seulement que les contrôles présents ne remontent rien ; cela ne remplace pas les tests de staging.');
  begin
    insert into public.admin_audit_logs(actor, action, resource, reason) values (auth.uid(), 'launch_readiness_audit_v29', 'launch_readiness', 'status=' || st || '; issues=' || issues || '; warnings=' || warns);
  exception when others then null; end;
  return report;
end $$;
revoke all on function public.run_launch_readiness_audit_v29() from public, anon;
grant execute on function public.run_launch_readiness_audit_v29() to authenticated;

-- ============================================================================
-- 5. DOSSIER COMPLET D'UN UTILISATEUR (fiche 360°)
-- ============================================================================
create or replace function public._dossier_try(p_sql text, p_default jsonb default '[]'::jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  execute p_sql into r;
  return coalesce(r, p_default);
exception when others then
  return p_default;
end $$;
revoke all on function public._dossier_try(text, jsonb) from public, anon, authenticated;

create or replace function public.admin_user_dossier_v84(p_user uuid) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare r jsonb; v_id text := p_user::text;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if not exists (select 1 from public.profiles where profiles.id = p_user) then raise exception 'Compte introuvable'; end if;
  select jsonb_build_object(
    'generated_at', now(),
    'generated_by', auth.uid(),
    'profile', to_jsonb(p) - 'referral_code',
    'email', u.email, 'last_sign_in_at', u.last_sign_in_at, 'email_confirmed_at', u.email_confirmed_at,
    'roles', public._dossier_try(format('select coalesce(jsonb_agg(role), %L::jsonb) from public.user_roles where user_id = %L', '[]', v_id)),
    'kyc', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(v) order by v.created_at desc), '[]'::jsonb) from public.identity_verifications v where v.user_id = %L$q$, v_id)),
    'courier_applications', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(c) order by c.created_at desc), '[]'::jsonb) from public.courier_applications c where c.user_id = %L$q$, v_id)),
    'shops', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(s) order by s.created_at desc), '[]'::jsonb) from public.shops s where s.owner_id = %L$q$, v_id)),
    'products', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select pr.id, pr.name, pr.status, pr.price_minor, pr.currency, pr.source, pr.created_at from public.products pr join public.shops s on s.id = pr.shop_id where s.owner_id = %L order by pr.created_at desc limit 200) x$q$, v_id)),
    'orders', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select o.id, o.status, o.total_minor, o.currency, o.delivery_mode, o.created_at, o.shop_id from public.orders o where o.customer_id = %L order by o.created_at desc limit 200) x$q$, v_id)),
    'sales', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select o.id, o.status, o.total_minor, o.currency, o.created_at from public.orders o join public.shops s on s.id = o.shop_id where s.owner_id = %L order by o.created_at desc limit 200) x$q$, v_id)),
    'wallets', public._dossier_try(format($q$select coalesce(jsonb_agg(jsonb_build_object('currency', w.currency, 'balance_minor', public._wallet_balance_minor(w.id))), '[]'::jsonb) from public.wallet_accounts w where w.user_id = %L$q$, v_id)),
    'transactions', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select t.id, t.kind, t.status, t.amount_minor, t.fee_minor, t.currency, t.reference, t.provider, t.recipient_phone, t.metadata, t.created_at from public.wallet_transactions t where t.user_id = %L order by t.created_at desc limit 500) x$q$, v_id)),
    'addresses', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) from public.addresses a where a.user_id = %L$q$, v_id)),
    'tickets', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc), '[]'::jsonb) from public.support_tickets t where t.user_id = %L$q$, v_id)),
    'reviews', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(rv) order by rv.created_at desc), '[]'::jsonb) from public.reviews rv where rv.reviewer_id = %L$q$, v_id)),
    'reports_against', public._dossier_try(format($q$select coalesce(jsonb_agg(to_jsonb(rp) order by rp.created_at desc), '[]'::jsonb) from public.reports rp where rp.kind = 'user' and rp.target_id = %L$q$, v_id)),
    'notifications', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select n.id, n.kind, n.title, n.body, n.created_at from public.notifications n where n.user_id = %L order by n.created_at desc limit 100) x$q$, v_id)),
    'audit', public._dossier_try(format($q$select coalesce(jsonb_agg(x), '[]'::jsonb) from (select l.action, l.reason, l.created_at from public.admin_audit_logs l where l.resource_id = %L order by l.created_at desc limit 200) x$q$, v_id))
  ) into r
  from public.profiles p left join auth.users u on u.id = p.id where p.id = p_user;
  begin
    insert into public.admin_audit_logs(actor, action, resource, resource_id, reason) values (auth.uid(), 'view_user_dossier_v84', 'user', p_user, 'consultation / impression du dossier complet');
  exception when others then null; end;
  return r;
end $$;
revoke all on function public.admin_user_dossier_v84(uuid) from public, anon;
grant execute on function public.admin_user_dossier_v84(uuid) to authenticated;

-- L'administration déverrouillée peut supprimer les fichiers KYC du bucket privé (le client Flutter appelle storage.remove).
drop policy if exists kyc_private_admin_delete_v84 on storage.objects;
create policy kyc_private_admin_delete_v84 on storage.objects for delete to authenticated
  using (bucket_id = 'kyc-private' and public.admin_unlocked());

-- Suppression ciblée : un fichier de pièce, un dossier KYC entier, une adresse, un ticket, un avis, une notification.
create or replace function public.admin_dossier_delete_v84(p_user uuid, p_kind text, p_id uuid, p_field text, p_reason text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare v_old text; v_paths text[] := '{}'; n int := 0;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Motif obligatoire (3 caractères minimum)'; end if;
  if p_kind = 'kyc_file' then
    if p_field not in ('identity_document_path','birth_certificate_path','guardian_document_path','recent_photo_path') then raise exception 'Champ inconnu'; end if;
    execute format('select %I from public.identity_verifications where id = $1 and user_id = $2', p_field) into v_old using p_id, p_user;
    if v_old is null then raise exception 'Fichier introuvable'; end if;
    execute format('update public.identity_verifications set %I = %s, updated_at = now() where id = $1 and user_id = $2', p_field,
                   case when p_field = 'recent_photo_path' then quote_literal('') else 'null' end) using p_id, p_user;
    v_paths := array[v_old];
  elsif p_kind = 'kyc_record' then
    select array_remove(array[identity_document_path, birth_certificate_path, guardian_document_path, recent_photo_path], null) into v_paths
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

-- ============================================================================
-- 6. SUPPRESSION DÉFINITIVE FORCÉE D'UNE BOUTIQUE (boutique de test, même avec historique)
-- ============================================================================
-- Supprime récursivement les lignes qui référencent la boutique (commandes, produits, avis, etc.).
-- Les écritures de portefeuille (wallet_transactions) ne sont JAMAIS supprimées : elles n'ont pas de clé étrangère vers les boutiques.
create or replace function public._cascade_delete_v84(p_table regclass, p_col name, p_ids text[], p_depth int default 0) returns bigint
language plpgsql security definer set search_path = public as $$
declare fk record; pk_col name; child_ids text[]; total bigint := 0; n bigint;
begin
  if p_depth > 8 then raise exception 'Profondeur de suppression excessive'; end if;
  if p_table::text in ('wallet_accounts','wallet_transactions','profiles','users','admin_audit_logs','finance_audit_runs') then
    raise exception 'Suppression refusée : des données protégées (%) dépendent de cette boutique', p_table::text;
  end if;
  select a.attname into pk_col from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
   where i.indrelid = p_table and i.indisprimary and i.indnatts = 1;
  if pk_col is not null then
    execute format('select coalesce(array_agg(%I::text), ''{}'') from %s where %I::text = any($1)', pk_col, p_table, p_col) into child_ids using p_ids;
    if coalesce(array_length(child_ids, 1), 0) > 0 then
      for fk in
        select c.conrelid::regclass as child_table, a.attname as child_col
        from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
        where c.contype = 'f' and c.confrelid = p_table and array_length(c.conkey, 1) = 1
      loop
        total := total + public._cascade_delete_v84(fk.child_table, fk.child_col, child_ids, p_depth + 1);
      end loop;
    end if;
  end if;
  execute format('delete from %s where %I::text = any($1)', p_table, p_col) using p_ids;
  get diagnostics n = row_count;
  return total + n;
end $$;
revoke all on function public._cascade_delete_v84(regclass, name, text[], int) from public, anon, authenticated;

create or replace function public.admin_force_purge_shop_v84(p_shop uuid, p_reason text, p_confirm_name text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare s public.shops%rowtype; v_rows bigint := 0; fk record; v_fin bigint := 0;
begin
  if not public.admin_unlocked() then raise exception 'admin_console_locked'; end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then raise exception 'Motif obligatoire (3 caractères minimum)'; end if;
  select * into s from public.shops where id = p_shop for update;
  if not found then raise exception 'Boutique introuvable'; end if;
  if coalesce(s.is_official, false) or coalesce(s.kind, 'pro') = 'platform' then raise exception 'La boutique officielle de la plateforme ne peut pas être supprimée ici'; end if;
  if lower(btrim(coalesce(p_confirm_name, ''))) <> lower(btrim(s.name)) then raise exception 'Confirmation : tapez exactement le nom de la boutique'; end if;
  -- Information : nombre d'écritures de portefeuille liées à ses commandes (conservées).
  begin
    select count(*) into v_fin from public.wallet_transactions t join public.orders o on t.reference like '%' || o.id::text where o.shop_id = p_shop;
  exception when others then v_fin := 0; end;
  for fk in
    select c.conrelid::regclass as child_table, a.attname as child_col
    from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
    where c.contype = 'f' and c.confrelid = 'public.shops'::regclass and array_length(c.conkey, 1) = 1
  loop
    v_rows := v_rows + public._cascade_delete_v84(fk.child_table, fk.child_col, array[p_shop::text], 1);
  end loop;
  delete from public.shops where id = p_shop;
  insert into public.admin_audit_logs(actor, action, resource, resource_id, reason)
    values (auth.uid(), 'shop_force_purged_v84', 'shop', p_shop, left(p_reason, 150) || ' | lignes liées supprimées: ' || v_rows || ' | écritures wallet conservées: ' || v_fin);
  return jsonb_build_object('shop_id', p_shop, 'purged', true, 'related_rows_deleted', v_rows, 'wallet_entries_kept', v_fin);
end $$;
revoke all on function public.admin_force_purge_shop_v84(uuid, text, text) from public, anon;
grant execute on function public.admin_force_purge_shop_v84(uuid, text, text) to authenticated;
