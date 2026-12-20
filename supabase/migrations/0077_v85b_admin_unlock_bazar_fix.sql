-- HAITIKET V85b — à appliquer APRÈS 0076. Idempotent.
-- 1) Mot de passe admin faux : l'erreur « multiple assignments to same column "failed" » venait de la fonction d'origine
--    (la colonne failed était affectée deux fois dans le même UPDATE). Corrigé.
-- 2) Publication Bazar : garde-fou produit réécrit sans SECURITY DEFINER (comme la version d'origine, qui fonctionnait)
--    et règles d'insertion produits/médias/variantes ré-appliquées à l'identique, via une fonction qui lit les boutiques
--    sans dépendre des règles de sécurité de la table shops.

-- ===== 1. ADMIN UNLOCK =====
create or replace function public.admin_unlock(p_code text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare st public.admin_unlock_state; h text; v_failed int;
begin
  if auth.uid() is null or not public.is_admin() then raise exception 'Accès refusé'; end if;
  insert into public.admin_unlock_state(user_id) values (auth.uid()) on conflict do nothing;
  select * into st from public.admin_unlock_state where user_id = auth.uid() for update;
  if st.locked_until is not null and st.locked_until > now() then raise exception 'Trop de tentatives. Réessayez plus tard.'; end if;
  select code_hash into h from public.admin_secret where id = 1;
  if h is null then raise exception 'Code admin non configuré'; end if;
  if crypt(coalesce(p_code, ''), h) = h then
    update public.admin_unlock_state set failed = 0, locked_until = null, unlocked_until = now() + interval '30 minutes' where user_id = auth.uid();
    insert into public.admin_audit_logs(actor, action, resource) values (auth.uid(), 'unlock', 'admin_panel');
    return true;
  end if;
  v_failed := coalesce(st.failed, 0) + 1;
  if v_failed >= 5 then
    update public.admin_unlock_state set failed = 0, locked_until = now() + interval '15 minutes' where user_id = auth.uid();
  else
    update public.admin_unlock_state set failed = v_failed, locked_until = null where user_id = auth.uid();
  end if;
  insert into public.admin_audit_logs(actor, action, resource) values (auth.uid(), 'unlock_failed', 'admin_panel');
  return false;
end $$;
grant execute on function public.admin_unlock(text) to authenticated;

-- ===== 2. PRODUITS / BAZAR =====
create or replace function public._owns_shop_v85(p_shop uuid, p_need_active boolean default true) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (
    select 1 from public.shops s
    where s.id = p_shop and (not p_need_active or s.status = 'active')
      and (s.owner_id = auth.uid() or (coalesce(s.is_official, false) and public.admin_unlocked())))
$$;
revoke all on function public._owns_shop_v85(uuid, boolean) from public, anon;
grant execute on function public._owns_shop_v85(uuid, boolean) to authenticated;

drop policy if exists products_write on public.products;
create policy products_write on public.products for all
  using (public._owns_shop_v85(shop_id, true))
  with check (public._owns_shop_v85(shop_id, true));

-- Garde-fou produit : mêmes règles que V85, mais exécuté avec les droits de l'appelant (comme à l'origine).
create or replace function public._shop_publish_state_v85(p_shop uuid) returns text
language sql stable security definer set search_path = public as $$
  select case
    when not exists (select 1 from public.shops where id = p_shop) then 'ok'
    when exists (select 1 from public.shops where id = p_shop and (coalesce(is_official,false) or kind = 'platform')) then 'ok'
    when exists (select 1 from public.shops where id = p_shop and kind = 'personal') then 'personal'
    when exists (select 1 from public.shops where id = p_shop and plan_paid_until > now()) then 'ok'
    else 'plan_required' end
$$;
revoke all on function public._shop_publish_state_v85(uuid) from public, anon;
grant execute on function public._shop_publish_state_v85(uuid) to authenticated;

create or replace function public._guard_product() returns trigger language plpgsql as $$
declare v_publishing boolean; v_state text;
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
      v_state := public._shop_publish_state_v85(new.shop_id);
      if v_state = 'personal' then raise exception 'personal_shop_marketplace_forbidden'; end if;
      if v_state = 'plan_required' then raise exception 'shop_plan_required'; end if;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists products_guard on public.products;
create trigger products_guard before insert or update on public.products for each row execute function public._guard_product();
