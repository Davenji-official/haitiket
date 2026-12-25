-- HAITIKET V96 — à appliquer APRÈS 0088. Idempotent.
-- Status : réservés à la boutique officielle et aux boutiques professionnelles (forfait payé) ; le Bazar ne publie plus.
-- Plusieurs médias, textes/stickers déplaçables (overlays), réactions emoji, nombre et liste des personnes qui ont vu chaque status.

create or replace function public._status_eligible_v94(p_shop uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.shops s where s.id = p_shop and s.status = 'active'
    and (coalesce(s.is_official, false) or s.kind = 'platform' or (s.kind = 'pro' and s.plan_paid_until > now()))) $$;
revoke all on function public._status_eligible_v94(uuid) from public, anon, authenticated;

alter table public.shop_statuses add column if not exists overlays jsonb not null default '[]'::jsonb;
alter table public.status_likes add column if not exists emoji text not null default '❤️';

create table if not exists public.status_views (
  status_id uuid not null references public.shop_statuses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  viewed_at timestamptz not null default now(),
  primary key (status_id, user_id)
);
alter table public.status_views enable row level security;
revoke all on public.status_views from anon, authenticated;

-- Publication (version 2 : légende + overlays)
create or replace function public.post_shop_status_v96(p_shop uuid, p_kind text, p_body text, p_bg text, p_media text, p_link text, p_product uuid, p_allow_reshare boolean, p_overlays jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  v_id := public.post_shop_status_v94(p_shop, p_kind, p_body, p_bg, p_media, p_link, p_product, p_allow_reshare);
  if p_overlays is not null and jsonb_typeof(p_overlays) = 'array' and jsonb_array_length(p_overlays) <= 12 and length(p_overlays::text) < 4000 then
    update public.shop_statuses set overlays = p_overlays where id = v_id;
  end if;
  return v_id;
end $$;
revoke all on function public.post_shop_status_v96(uuid,text,text,text,text,text,uuid,boolean,jsonb) from public, anon;
grant execute on function public.post_shop_status_v96(uuid,text,text,text,text,text,uuid,boolean,jsonb) to authenticated;

-- Le contrôle « texte obligatoire pour un status texte » reste dans v94 ; un status texte sans légende mais avec overlay est accepté côté client (légende = texte de l'overlay).

-- Vue d'un status (compte une seule fois par personne ; le propriétaire ne compte pas)
create or replace function public.view_status_v96(p_status uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_shop uuid;
begin
  select shop_id into v_shop from public.shop_statuses where id = p_status and expires_at > now();
  if v_shop is null or auth.uid() is null or not public._can_see_status_v95(v_shop) then return; end if;
  if exists (select 1 from public.shops where id = v_shop and owner_id = auth.uid()) then return; end if;
  insert into public.status_views(status_id, user_id) values (p_status, auth.uid()) on conflict do nothing;
end $$;
revoke all on function public.view_status_v96(uuid) from public, anon;
grant execute on function public.view_status_v96(uuid) to authenticated;

-- Réaction emoji (même emoji = retire ; autre emoji = remplace)
create or replace function public.react_status_v96(p_status uuid, p_emoji text) returns text
language plpgsql security definer set search_path = public as $$
declare v_shop uuid; v_owner uuid; v_name text; v_old text;
begin
  if p_emoji is null or char_length(p_emoji) > 8 or char_length(p_emoji) < 1 then raise exception 'Réaction invalide'; end if;
  select shop_id into v_shop from public.shop_statuses where id = p_status and expires_at > now();
  if v_shop is null or not public._can_see_status_v95(v_shop) then raise exception 'Status indisponible'; end if;
  select emoji into v_old from public.status_likes where status_id = p_status and user_id = auth.uid();
  if v_old = p_emoji then
    delete from public.status_likes where status_id = p_status and user_id = auth.uid();
    return null;
  end if;
  insert into public.status_likes(status_id, user_id, emoji) values (p_status, auth.uid(), p_emoji)
    on conflict (status_id, user_id) do update set emoji = excluded.emoji, created_at = now();
  if v_old is null then
    select owner_id into v_owner from public.shops where id = v_shop;
    select coalesce(nullif(display_name,''), 'Un abonné') into v_name from public.profiles where id = auth.uid();
    if v_owner is not null and v_owner <> auth.uid() then
      begin insert into public.notifications(user_id, kind, title, body) values (v_owner, 'info', p_emoji || ' Réaction à votre status', v_name || ' a réagi à votre status.'); exception when others then null; end;
    end if;
  end if;
  return p_emoji;
end $$;
revoke all on function public.react_status_v96(uuid, text) from public, anon;
grant execute on function public.react_status_v96(uuid, text) to authenticated;

-- Liste de lecture pour l'abonné : ajoute sa réaction
create or replace function public.shop_statuses_v94(p_shop uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public._can_see_status_v95(p_shop) then coalesce((
    select jsonb_agg(to_jsonb(t) || jsonb_build_object(
        'likes', (select count(*) from public.status_likes l where l.status_id = t.id),
        'my_reaction', (select l.emoji from public.status_likes l where l.status_id = t.id and l.user_id = auth.uid()),
        'liked', exists (select 1 from public.status_likes l where l.status_id = t.id and l.user_id = auth.uid()),
        'replies', (select count(*) from public.status_replies r where r.status_id = t.id),
        'views', (select count(*) from public.status_views v where v.status_id = t.id),
        'mine', exists (select 1 from public.shops s where s.id = t.shop_id and s.owner_id = auth.uid())) order by t.created_at)
    from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb) else '[]'::jsonb end $$;

create or replace function public.my_shop_statuses_v94(p_shop uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from public.shops where id = p_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object(
      'likes', (select count(*) from public.status_likes l where l.status_id = t.id),
      'replies', (select count(*) from public.status_replies r where r.status_id = t.id),
      'views', (select count(*) from public.status_views v where v.status_id = t.id)) order by t.created_at desc)
    from public.shop_statuses t where t.shop_id = p_shop and t.expires_at > now()), '[]'::jsonb);
end $$;

-- Qui a vu / réagi (propriétaire seulement)
create or replace function public.status_viewers_v96(p_status uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_shop uuid;
begin
  select shop_id into v_shop from public.shop_statuses where id = p_status;
  if v_shop is null or not exists (select 1 from public.shops where id = v_shop and owner_id = auth.uid()) then raise exception 'Accès refusé'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('name', coalesce(nullif(p.display_name,''), 'Abonné'), 'viewed_at', v.viewed_at, 'emoji', l.emoji) order by v.viewed_at desc)
    from public.status_views v left join public.profiles p on p.id = v.user_id
    left join public.status_likes l on l.status_id = v.status_id and l.user_id = v.user_id
    where v.status_id = p_status), '[]'::jsonb);
end $$;
revoke all on function public.status_viewers_v96(uuid) from public, anon;
grant execute on function public.status_viewers_v96(uuid) to authenticated;
