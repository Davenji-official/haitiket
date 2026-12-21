-- HAITIKET V87 — à appliquer APRÈS 0079. Idempotent.
-- Forfait Bazar : UN paiement (bazar_fee_usd, 2 USD par défaut) couvre toutes les annonces de la personne (maximum 10)
-- pendant 14 jours. Tant que le forfait est valide, publier une nouvelle annonce est GRATUIT.
-- À l'expiration, un seul nouveau paiement réactive d'un coup toutes ses annonces publiées.

create table if not exists public.bazar_passes (
  user_id uuid primary key references auth.users(id) on delete cascade,
  paid_until timestamptz not null,
  updated_at timestamptz not null default now()
);
alter table public.bazar_passes enable row level security;
revoke all on public.bazar_passes from anon, authenticated;

-- Reprise : les personnes qui ont déjà des annonces payées encore valides ne repaient pas.
insert into public.bazar_passes(user_id, paid_until)
select s.owner_id, max(p.paid_until)
from public.products p join public.shops s on s.id = p.shop_id
where p.source = 'bazar' and p.paid_until > now() and s.kind = 'personal'
group by s.owner_id
on conflict (user_id) do nothing;

create or replace function public.bazar_pass_status_v87() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'active', coalesce((select paid_until > now() from public.bazar_passes where user_id = auth.uid()), false),
    'paid_until', (select paid_until from public.bazar_passes where user_id = auth.uid()),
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
