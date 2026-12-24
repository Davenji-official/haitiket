-- HAITIKET V93 — à appliquer APRÈS 0085. Idempotent.
-- 1. Messagerie : une seule bulle par paire d'utilisateurs ; réponse à un message ; produits évoqués dans la même bulle.
-- 2. Diffusion : date de début et de fin, programmation, suppression de l'historique ; nettoyage des historiques.
-- 3. Livreur : afficher ou non son numéro d'appel et son WhatsApp.
-- 4. Bazar : la photo du profil du particulier sert de logo à son Bazar.

-- ===== 1. MESSAGERIE =====
alter table public.messages add column if not exists reply_to uuid references public.messages(id) on delete set null;

create or replace function public.start_conversation(p_kind text, p_ref uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); other uuid; subj text; cid uuid; cust uuid; owner uuid;
begin
  if uid is null then raise exception 'Connexion requise'; end if;
  if p_kind = 'product' then
    select s.owner_id, p.name into other, subj from public.products p join public.shops s on s.id = p.shop_id
      where p.id = p_ref and p.status = 'published' and s.status = 'active';
  elsif p_kind = 'listing' then
    select seller_id, title into other, subj from public.listings where id = p_ref and status = 'published';
  elsif p_kind = 'order' then
    select o.customer_id, s.owner_id into cust, owner from public.orders o join public.shops s on s.id = o.shop_id where o.id = p_ref;
    if uid = cust then other := owner; elsif uid = owner then other := cust; else raise exception 'Accès refusé'; end if;
    subj := 'Commande ' || left(p_ref::text, 8);
  else
    raise exception 'Type invalide';
  end if;
  if other is null then raise exception 'Introuvable'; end if;
  if other = uid then raise exception 'Vous ne pouvez pas vous écrire à vous-même'; end if;
  -- UNE SEULE bulle de conversation par paire d'utilisateurs, quel que soit le produit / la commande évoqué(e).
  select c.id into cid from public.conversations c
    where exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.user_id = uid)
      and exists (select 1 from public.conversation_members m where m.conversation_id = c.id and m.user_id = other)
      and (select count(*) from public.conversation_members m where m.conversation_id = c.id) = 2
    order by coalesce((select max(x.created_at) from public.messages x where x.conversation_id = c.id), c.created_at) desc
    limit 1;
  if cid is null then
    insert into public.conversations(subject, context_kind, context_id) values (subj, p_kind, p_ref) returning id into cid;
    insert into public.conversation_members(conversation_id, user_id) values (cid, uid), (cid, other);
  else
    if not exists (select 1 from public.conversations c where c.id = cid and c.context_kind = p_kind and c.context_id = p_ref) then
      update public.conversations set subject = subj, context_kind = p_kind, context_id = p_ref where id = cid;
      if p_kind = 'product' then
        insert into public.messages(conversation_id, sender_id, body, kind, product_id) values (cid, uid, '🛍 ' || left(coalesce(subj, 'Produit'), 80), 'product', p_ref);
      end if;
    end if;
  end if;
  return cid;
end $$;
grant execute on function public.start_conversation(text, uuid) to authenticated;

-- ===== 2. DIFFUSION =====
alter table public.admin_broadcasts add column if not exists status text not null default 'sent';
alter table public.admin_broadcasts add column if not exists starts_at timestamptz;
alter table public.admin_broadcasts add column if not exists expires_at timestamptz;
alter table public.admin_broadcasts add column if not exists banner_id uuid;
alter table public.notifications add column if not exists broadcast_id uuid;
create index if not exists notifications_broadcast_idx on public.notifications(broadcast_id) where broadcast_id is not null;

create or replace function public._deliver_broadcast_v92(p_id uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare b public.admin_broadcasts; n integer := 0; v_banner uuid;
begin
  select * into b from public.admin_broadcasts where id = p_id for update;
  if b.id is null or b.status <> 'scheduled' and b.status <> 'sent' then return 0; end if;
  if exists (select 1 from public.notifications where broadcast_id = p_id) then return 0; end if;
  insert into public.notifications(user_id, kind, title, body, image_url, link_url, coupon_code, broadcast_id)
  select p.id, 'broadcast', b.title, b.body, b.image_url, b.link_url, b.coupon_code, b.id
  from public.profiles p
  where coalesce(p.account_status,'active') = 'active' and not coalesce(p.suspended,false)
    and (case b.audience
      when 'all' then true
      when 'customers' then exists(select 1 from public.orders o where o.customer_id = p.id)
      when 'sellers' then exists(select 1 from public.shops s where s.owner_id = p.id)
      when 'couriers' then exists(select 1 from public.courier_applications c where c.user_id = p.id and c.status = 'approved')
      when 'active30' then p.last_seen_at > now() - interval '30 days'
      when 'inactive30' then (p.last_seen_at is null or p.last_seen_at <= now() - interval '30 days')
      else false end);
  get diagnostics n = row_count;
  if b.with_banner then
    begin
      insert into public.platform_announcements(title, body, severity, created_by)
      values (left(b.title,100), left(b.body,1200), 'info', b.created_by) returning id into v_banner;
    exception when others then v_banner := null; end;
  end if;
  update public.admin_broadcasts set status = 'sent', recipients = n, banner_id = v_banner where id = p_id;
  return n;
end $$;
revoke all on function public._deliver_broadcast_v92(uuid) from public, anon, authenticated;

create or replace function public.admin_send_broadcast_v92(
  p_title text, p_body text, p_image text default null, p_link text default null, p_coupon text default null,
  p_audience text default 'all', p_banner boolean default false, p_start timestamptz default null, p_end timestamptz default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid; n integer := 0; v_coupon text := nullif(upper(trim(coalesce(p_coupon,''))),''); v_img text := nullif(trim(coalesce(p_image,'')),''); v_link text := nullif(trim(coalesce(p_link,'')),''); v_status text;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if char_length(btrim(coalesce(p_title,''))) < 2 or char_length(p_title) > 100 then raise exception 'Titre requis (2 à 100 caractères)'; end if;
  if char_length(btrim(coalesce(p_body,''))) < 2 or char_length(p_body) > 1200 then raise exception 'Message requis (2 à 1200 caractères)'; end if;
  if p_audience not in ('all','customers','sellers','couriers','active30','inactive30') then raise exception 'Audience invalide'; end if;
  if v_link is not null and v_link !~* '^https://' then raise exception 'Le lien doit commencer par https://'; end if;
  if v_img is not null and v_img !~* '^https://' then raise exception 'L''image doit être une adresse https://'; end if;
  if v_coupon is not null and not exists(select 1 from public.coupons where code = v_coupon and active and (expires_at is null or expires_at > now())) then raise exception 'Coupon introuvable, inactif ou expiré'; end if;
  if p_end is not null and p_end <= now() then raise exception 'La date de fin est déjà passée'; end if;
  if p_start is not null and p_end is not null and p_end <= p_start then raise exception 'La fin doit être après le début'; end if;
  v_status := case when p_start is not null and p_start > now() then 'scheduled' else 'sent' end;
  insert into public.admin_broadcasts(title, body, image_url, link_url, coupon_code, audience, recipients, with_banner, created_by, status, starts_at, expires_at)
  values (trim(p_title), trim(p_body), v_img, v_link, v_coupon, p_audience, 0, coalesce(p_banner,false), auth.uid(), v_status, p_start, p_end) returning id into v_id;
  if v_status = 'sent' then n := public._deliver_broadcast_v92(v_id); end if;
  insert into public.admin_audit_logs(actor, action, resource, resource_id, reason) values (auth.uid(), 'send_broadcast_v92', 'broadcast', v_id, left(trim(p_title) || ' → ' || v_status || ' ' || n || ' destinataires', 200));
  return jsonb_build_object('id', v_id, 'status', v_status, 'recipients', n);
end $$;
revoke all on function public.admin_send_broadcast_v92(text,text,text,text,text,text,boolean,timestamptz,timestamptz) from public, anon;
grant execute on function public.admin_send_broadcast_v92(text,text,text,text,text,text,boolean,timestamptz,timestamptz) to authenticated;

create or replace function public.admin_list_broadcasts_v92(p_limit integer default 50)
returns table(id uuid, title text, body text, audience text, recipients integer, status text, starts_at timestamptz, expires_at timestamptz, coupon_code text, link_url text, image_url text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  return query select b.id, b.title, b.body, b.audience, b.recipients, b.status, b.starts_at, b.expires_at, b.coupon_code, b.link_url, b.image_url, b.created_at
    from public.admin_broadcasts b order by b.created_at desc limit greatest(1, least(coalesce(p_limit,50), 200));
end $$;
revoke all on function public.admin_list_broadcasts_v92(integer) from public, anon;
grant execute on function public.admin_list_broadcasts_v92(integer) to authenticated;

create or replace function public.admin_delete_broadcast_v92(p_id uuid, p_with_notifications boolean default false) returns boolean
language plpgsql security definer set search_path = public as $$
declare b public.admin_broadcasts;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  select * into b from public.admin_broadcasts where id = p_id;
  if b.id is null then return false; end if;
  if p_with_notifications then
    delete from public.notifications where broadcast_id = p_id;
    if b.banner_id is not null then begin delete from public.platform_announcements where id = b.banner_id; exception when others then null; end; end if;
  end if;
  delete from public.admin_broadcasts where id = p_id;
  insert into public.admin_audit_logs(actor, action, resource, resource_id, reason) values (auth.uid(), 'broadcast_deleted_v92', 'broadcast', p_id, left(b.title, 100) || case when p_with_notifications then ' (+ notifications retirées)' else '' end);
  return true;
end $$;
revoke all on function public.admin_delete_broadcast_v92(uuid, boolean) from public, anon;
grant execute on function public.admin_delete_broadcast_v92(uuid, boolean) to authenticated;

-- Nettoyage d'historiques (jamais les journaux d'audit ni les écritures financières).
create or replace function public.admin_purge_history_v92(p_kind text, p_before timestamptz, p_reason text) returns integer
language plpgsql security definer set search_path = public as $$
declare n integer := 0;
begin
  if not public.admin_unlocked() then raise exception 'Accès refusé : console verrouillée'; end if;
  if char_length(btrim(coalesce(p_reason,''))) < 3 then raise exception 'Motif obligatoire (3 caractères minimum)'; end if;
  if p_before is null or p_before > now() then raise exception 'Date limite invalide'; end if;
  if p_kind = 'broadcasts' then delete from public.admin_broadcasts where created_at < p_before and status <> 'scheduled';
  elsif p_kind = 'notifications' then delete from public.notifications where created_at < p_before;
  elsif p_kind = 'search_log' then delete from public.search_log where created_at < p_before;
  elsif p_kind = 'tracking' then
    begin delete from public.product_events where created_at < p_before; exception when others then null; end;
  else raise exception 'Type d''historique inconnu'; end if;
  get diagnostics n = row_count;
  insert into public.admin_audit_logs(actor, action, resource, reason) values (auth.uid(), 'history_purged_v92', p_kind, left(p_reason, 120) || ' | avant ' || p_before::date::text || ' | ' || n || ' lignes');
  return n;
end $$;
revoke all on function public.admin_purge_history_v92(text, timestamptz, text) from public, anon;
grant execute on function public.admin_purge_history_v92(text, timestamptz, text) to authenticated;

create or replace function public.process_broadcasts_cron_v92() returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.admin_broadcasts where status = 'scheduled' and starts_at <= now() order by starts_at limit 20 loop
    perform public._deliver_broadcast_v92(r.id);
  end loop;
  delete from public.notifications where broadcast_id in (select id from public.admin_broadcasts where expires_at is not null and expires_at < now());
  begin
    delete from public.platform_announcements where id in (select banner_id from public.admin_broadcasts where banner_id is not null and expires_at is not null and expires_at < now());
  exception when others then null; end;
end $$;
revoke all on function public.process_broadcasts_cron_v92() from public, anon, authenticated;
do $$ begin perform cron.unschedule('haitiket-broadcasts-v92'); exception when others then null; end $$;
do $$ begin perform cron.schedule('haitiket-broadcasts-v92', '* * * * *', 'select public.process_broadcasts_cron_v92()');
exception when others then raise notice 'pg_cron indisponible : les diffusions programmées ne partiront pas automatiquement.'; end $$;

-- ===== 3. LIVREUR : NUMÉROS VISIBLES =====
alter table public.courier_applications add column if not exists share_call boolean not null default true;
alter table public.courier_applications add column if not exists share_whatsapp boolean not null default true;

create or replace function public.update_my_courier_contact_v92(p_share_call boolean, p_share_whatsapp boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'Connexion requise'; end if;
  update public.courier_applications set share_call = coalesce(p_share_call, true), share_whatsapp = coalesce(p_share_whatsapp, true)
   where user_id = auth.uid() and status = 'approved';
  get diagnostics n = row_count;
  if n = 0 then raise exception 'Seul un livreur approuvé peut régler ses contacts'; end if;
  return jsonb_build_object('share_call', p_share_call, 'share_whatsapp', p_share_whatsapp);
end $$;
revoke all on function public.update_my_courier_contact_v92(boolean, boolean) from public, anon;
grant execute on function public.update_my_courier_contact_v92(boolean, boolean) to authenticated;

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
      'phone', case when coalesce(ca.share_call, true) then coalesce(nullif(p.phone,''), ca.phone) end,
      'whatsapp', case when coalesce(ca.share_whatsapp, true) then coalesce(nullif(p.whatsapp,''), nullif(p.phone,''), ca.phone) end))
      from (select 1) x
      left join public.profiles p on p.id = j.courier_id
      left join lateral (select c.full_name, c.phone, c.share_call, c.share_whatsapp from public.courier_applications c where c.user_id = j.courier_id order by c.created_at desc limit 1) ca on true), '[]'::jsonb);
  end if;
  return res;
end $$;
revoke all on function public.order_contacts(uuid) from public, anon;
grant execute on function public.order_contacts(uuid) to authenticated;

-- ===== 4. BAZAR : PHOTO DE PROFIL = LOGO DU BAZAR =====
create or replace function public._sync_bazar_logo_v92() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.avatar_url is not null and new.avatar_url <> '' then
    update public.shops set logo_url = new.avatar_url where owner_id = new.id and kind = 'personal';
  end if;
  return new;
end $$;
drop trigger if exists profiles_sync_bazar_logo_v92 on public.profiles;
create trigger profiles_sync_bazar_logo_v92 after insert or update of avatar_url on public.profiles
  for each row execute function public._sync_bazar_logo_v92();

create or replace function public._bazar_logo_on_insert_v92() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.kind = 'personal' then
    select avatar_url into new.logo_url from public.profiles where id = new.owner_id;
  end if;
  return new;
end $$;
drop trigger if exists shops_bazar_logo_v92 on public.shops;
create trigger shops_bazar_logo_v92 before insert on public.shops for each row execute function public._bazar_logo_on_insert_v92();

update public.shops s set logo_url = p.avatar_url
from public.profiles p where p.id = s.owner_id and s.kind = 'personal' and p.avatar_url is not null and p.avatar_url <> '';
