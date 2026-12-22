-- HAITIKET V89 — à appliquer APRÈS 0081. Idempotent.
-- 1. Conversion HTG <-> USD avec DEUX taux distincts, modifiables dans l'administration :
--    fx_usd_to_htg : gourdes reçues pour 1 USD converti       (USD -> HTG)
--    fx_htg_to_usd : gourdes à payer pour obtenir 1 USD       (HTG -> USD)
--    La conversion ne plante plus si la notification échoue ; les messages d'erreur sont explicites.
-- 2. Paiement du forfait Bazar depuis une bannière (sans passer par une annonce).

-- ===== 1. TAUX DE CHANGE =====
insert into public.platform_settings(key, value)
select 'fx_usd_to_htg', coalesce((select nullif(value,'') from public.platform_settings where key in ('usd_htg_convert_rate','usd_htg_rate') order by key limit 1), '130')
on conflict (key) do nothing;
insert into public.platform_settings(key, value)
select 'fx_htg_to_usd', coalesce((select nullif(value,'') from public.platform_settings where key in ('usd_htg_convert_rate','usd_htg_rate') order by key limit 1), '130')
on conflict (key) do nothing;
insert into public.platform_settings(key, value) values ('wallet_conversion_fee_bps','0') on conflict (key) do nothing;

create or replace function public._fx_rate(p_from text) returns numeric
language plpgsql stable security definer set search_path = public as $$
declare r numeric;
begin
  begin
    select nullif(value,'')::numeric into r from public.platform_settings
     where key = case when p_from = 'USD' then 'fx_usd_to_htg' else 'fx_htg_to_usd' end;
  exception when others then r := null; end;
  if r is null or r <= 0 then
    begin
      select nullif(value,'')::numeric into r from public.platform_settings where key in ('usd_htg_convert_rate','usd_htg_rate') order by key limit 1;
    exception when others then r := null; end;
  end if;
  if r is null or r <= 0 then return null; end if;
  return r;
end $$;
revoke all on function public._fx_rate(text) from public, anon, authenticated;

create or replace function public.wallet_conversion_quote(p_from text, p_amount_minor bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r numeric; fee_bps integer := 0; gross bigint; fee bigint; v_to text;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  if p_from not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'Montant invalide'; end if;
  r := public._fx_rate(p_from);
  if r is null then raise exception 'Taux de conversion non configuré : administration > Réglages > taux de change'; end if;
  begin select coalesce(nullif(value,'')::int, 0) into fee_bps from public.platform_settings where key = 'wallet_conversion_fee_bps'; exception when others then fee_bps := 0; end;
  v_to := case when p_from = 'HTG' then 'USD' else 'HTG' end;
  -- USD -> HTG : montant × taux ; HTG -> USD : montant ÷ taux
  gross := case when p_from = 'HTG' then floor(p_amount_minor / r)::bigint else floor(p_amount_minor * r)::bigint end;
  fee := floor(gross * coalesce(fee_bps, 0) / 10000.0)::bigint;
  return jsonb_build_object('rate', r, 'from', p_from, 'to', v_to, 'from_minor', p_amount_minor, 'gross_minor', gross, 'fee_minor', fee, 'to_minor', gross - fee, 'fee_bps', coalesce(fee_bps, 0));
end $$;
revoke all on function public.wallet_conversion_quote(text,bigint) from public, anon;
grant execute on function public.wallet_conversion_quote(text,bigint) to authenticated;

create or replace function public.wallet_convert(p_from text, p_amount_minor bigint, p_request uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); q jsonb; a_from uuid; a_to uuid; v_to text; bal bigint; ref_out text; ref_in text; v_min bigint;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if p_request is null then raise exception 'Identifiant de demande manquant'; end if;
  if p_from not in ('HTG','USD') then raise exception 'Devise invalide'; end if;
  v_min := case when p_from = 'HTG' then 2000 else 100 end;
  if p_amount_minor is null or p_amount_minor < v_min then raise exception 'Montant minimum : % %', (v_min / 100), p_from; end if;
  ref_out := 'CONV:' || p_request::text || ':OUT';
  ref_in := 'CONV:' || p_request::text || ':IN';
  if exists (select 1 from public.wallet_transactions where reference = ref_out and user_id = uid) then
    return jsonb_build_object('status', 'already_done');
  end if;
  q := public.wallet_conversion_quote(p_from, p_amount_minor);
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

-- ===== 2. FORFAIT BAZAR PAYABLE DIRECTEMENT =====
create or replace function public.pay_bazar_pass_from_wallet() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); fee numeric; amt bigint; aid uuid; bal bigint; v_prev timestamptz; v_until timestamptz; ref text; n int;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if not exists (select 1 from public.shops where owner_id = uid and kind = 'personal' and status = 'active') then raise exception 'Ouvrez d’abord votre Bazar'; end if;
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
