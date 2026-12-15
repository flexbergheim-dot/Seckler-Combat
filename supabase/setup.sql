-- =====================================================================
-- Seckler Combat – Datenbank (Etappe 1: Login, Lobby, Tabelle, 4 gewinnt)
-- Komplett in den Supabase "SQL Editor" einfügen und auf "Run" drücken.
-- Darf beliebig oft ausgeführt werden (Updates einfach erneut ausführen).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists private;
revoke all on schema private from public;

-- ---------------------------------------------------------------------
-- Tabellen
-- ---------------------------------------------------------------------
create table if not exists public.players (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  emoji      text not null,
  color      text not null,
  is_admin   boolean not null default false,
  created_at timestamptz not null default now()
);
create unique index if not exists players_name_uq  on public.players (lower(name));
create unique index if not exists players_emoji_uq on public.players (emoji);
create unique index if not exists players_color_uq on public.players (color);

create table if not exists private.player_secrets (
  player_id       uuid primary key references public.players(id) on delete cascade,
  pin_hash        text not null,
  failed_attempts int not null default 0,
  locked_until    timestamptz
);

create table if not exists private.sessions (
  token      uuid primary key default gen_random_uuid(),
  player_id  uuid not null references public.players(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.matches (
  id            uuid primary key default gen_random_uuid(),
  game          text not null,
  p1            uuid not null references public.players(id) on delete cascade,
  p2            uuid not null references public.players(id) on delete cascade,
  status        text not null default 'active' check (status in ('active','finished','abandoned')),
  turn          uuid,
  turn_deadline timestamptz,
  state         jsonb not null default '{}'::jsonb,
  winner        uuid,
  is_draw       boolean not null default false,
  ranked        boolean not null default true,
  end_reason    text,
  p1_seen       timestamptz not null default now(),
  p2_seen       timestamptz not null default now(),
  created_at    timestamptz not null default now(),
  finished_at   timestamptz
);
create index if not exists matches_p1_idx on public.matches (p1, status);
create index if not exists matches_p2_idx on public.matches (p2, status);

create table if not exists public.challenges (
  id          uuid primary key default gen_random_uuid(),
  from_player uuid not null references public.players(id) on delete cascade,
  to_player   uuid not null references public.players(id) on delete cascade,
  game        text not null,
  status      text not null default 'pending'
              check (status in ('pending','accepted','declined','cancelled')),
  match_id    uuid references public.matches(id) on delete set null,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Zugriffsrechte: Lesen ja, Schreiben nur über die Funktionen unten
-- ---------------------------------------------------------------------
alter table public.players    enable row level security;
alter table public.matches    enable row level security;
alter table public.challenges enable row level security;
alter table private.player_secrets enable row level security;
alter table private.sessions       enable row level security;

drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (true);
drop policy if exists "read matches" on public.matches;
create policy "read matches" on public.matches for select using (true);
drop policy if exists "read challenges" on public.challenges;
create policy "read challenges" on public.challenges for select using (true);

-- Ewige Tabelle (nur gewertete, beendete Spiele)
create or replace view public.leaderboard with (security_invoker = on) as
select p.id, p.name, p.emoji, p.color,
       count(m.id)                                                  as games,
       count(m.id) filter (where m.winner = p.id)                   as wins,
       count(m.id) filter (where m.is_draw)                         as draws,
       count(m.id) filter (where m.winner is not null and m.winner <> p.id) as losses,
       3 * count(m.id) filter (where m.winner = p.id)
         + count(m.id) filter (where m.is_draw)                     as points
from public.players p
left join public.matches m
  on m.status = 'finished' and m.ranked and (m.p1 = p.id or m.p2 = p.id)
group by p.id;

grant select on public.leaderboard, public.players, public.matches, public.challenges to anon, authenticated;

-- ---------------------------------------------------------------------
-- Hilfsfunktionen (nicht von außen aufrufbar)
-- ---------------------------------------------------------------------
create or replace function private.player_from_token(p_token uuid)
returns uuid language plpgsql security definer set search_path = public, private as $$
declare v uuid;
begin
  select player_id into v from private.sessions where token = p_token;
  if v is null then raise exception 'not_logged_in'; end if;
  return v;
end $$;

-- 3er-Regel: max. 3 gewertete Spiele am Stück gegen denselben Gegner.
-- Zurückgesetzt, sobald einer von beiden gegen jemand anderen gespielt hat.
create or replace function private.pair_ranked(a uuid, b uuid)
returns boolean language plpgsql security definer set search_path = public, private as $$
declare t timestamptz; n int;
begin
  select greatest(
    coalesce((select max(finished_at) from matches
              where status = 'finished' and (p1 = a or p2 = a) and not (p1 = b or p2 = b)), '-infinity'),
    coalesce((select max(finished_at) from matches
              where status = 'finished' and (p1 = b or p2 = b) and not (p1 = a or p2 = a)), '-infinity'))
  into t;
  select count(*) into n from matches
   where status = 'finished'
     and ((p1 = a and p2 = b) or (p1 = b and p2 = a))
     and finished_at > t;
  return n < 3;
end $$;

-- Verwaiste Spiele aufräumen (beide länger als 3 Minuten weg)
create or replace function private.cleanup_stale()
returns void language sql security definer set search_path = public, private as $$
  update matches set status = 'abandoned', finished_at = now(), end_reason = 'abandoned',
         turn = null, turn_deadline = null
   where status = 'active' and greatest(p1_seen, p2_seen) < now() - interval '3 minutes';
  update challenges set status = 'cancelled'
   where status = 'pending' and created_at < now() - interval '1 minute';
$$;

create or replace function private.is_busy(p uuid)
returns boolean language sql security definer set search_path = public, private as $$
  select exists(select 1 from matches where status = 'active' and (p1 = p or p2 = p));
$$;

create or replace function private.finish(p_match uuid, p_winner uuid, p_draw boolean, p_reason text)
returns void language sql security definer set search_path = public, private as $$
  update matches
     set status = 'finished', winner = p_winner, is_draw = p_draw, end_reason = p_reason,
         finished_at = now(), turn = null, turn_deadline = null
   where id = p_match;
$$;

-- 4 gewinnt: Brett = 42 Felder (Zeile 0 oben), 0 leer, 1 = Spieler 1, 2 = Spieler 2
create or replace function private.c4_cell(b jsonb, r int, c int)
returns int language sql immutable as $$
  select case when r < 0 or r > 5 or c < 0 or c > 6 then -1 else (b->>(r*7+c))::int end;
$$;

create or replace function private.c4_winner(b jsonb)
returns int language plpgsql immutable set search_path = private as $$
declare r int; c int; v int; d int; dr int[] := array[0,1,1,1]; dc int[] := array[1,0,1,-1];
begin
  for r in 0..5 loop
    for c in 0..6 loop
      v := c4_cell(b, r, c);
      if v > 0 then
        for d in 1..4 loop
          if c4_cell(b, r+dr[d],   c+dc[d])   = v
         and c4_cell(b, r+2*dr[d], c+2*dc[d]) = v
         and c4_cell(b, r+3*dr[d], c+3*dc[d]) = v then
            return v;
          end if;
        end loop;
      end if;
    end loop;
  end loop;
  return 0;
end $$;

-- Setzt einen Stein für den Spieler, der dran ist (ohne Rechteprüfung)
create or replace function private.c4_apply(p_match uuid, p_col int)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; b jsonb; r int; row_found int := -1; who int; w int;
begin
  select * into m from matches where id = p_match;
  b := m.state->'board';
  for r in reverse 5..0 loop
    if (b->>(r*7+p_col))::int = 0 then row_found := r; exit; end if;
  end loop;
  if row_found < 0 then raise exception 'column_full'; end if;

  who := case when m.turn = m.p1 then 1 else 2 end;
  b := jsonb_set(b, array[(row_found*7+p_col)::text], to_jsonb(who));
  update matches set state = jsonb_set(jsonb_set(state, '{board}', b), '{last}', to_jsonb(row_found*7+p_col))
   where id = p_match;

  w := c4_winner(b);
  if w > 0 then
    perform finish(p_match, case when w = 1 then m.p1 else m.p2 end, false, 'win');
  elsif not exists (select 1 from jsonb_array_elements_text(b) e where e::int = 0) then
    perform finish(p_match, null, true, 'draw');
  else
    update matches
       set turn = case when m.turn = m.p1 then m.p2 else m.p1 end,
           turn_deadline = now() + interval '20 seconds'
     where id = p_match;
  end if;
end $$;

-- "Bin noch da"-Prüfung: merkt sich den Herzschlag, wertet Weggehen, macht ggf. den Zufallszug.
-- Beide länger als 3 Minuten weg -> abgebrochen (zählt nicht).
-- Einer länger als 60 Sekunden weg -> wer zuerst weg war, verliert.
create or replace function private.match_tick(p_match uuid, me uuid, p_autoplay boolean)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; my_old timestamptz; opp_seen timestamptz; opp uuid; v_col int;
begin
  select * into m from matches where id = p_match for update;
  if m.id is null or m.status <> 'active' then return; end if;
  if m.p1 = me then my_old := m.p1_seen; opp_seen := m.p2_seen; opp := m.p2;
  else              my_old := m.p2_seen; opp_seen := m.p1_seen; opp := m.p1; end if;

  if greatest(my_old, opp_seen) < now() - interval '3 minutes' then
    update matches set status = 'abandoned', end_reason = 'abandoned', finished_at = now(),
           turn = null, turn_deadline = null
     where id = p_match;
    return;
  end if;
  if least(my_old, opp_seen) < now() - interval '60 seconds' then
    perform finish(p_match, case when my_old < opp_seen then opp else me end, false, 'left');
    return;
  end if;

  if m.p1 = me then update matches set p1_seen = now() where id = p_match;
  else              update matches set p2_seen = now() where id = p_match; end if;

  if p_autoplay and m.game = 'connect4' and m.turn_deadline < now() - interval '1 second' then
    -- Zeit abgelaufen: zufälliger Zug für den Spieler, der dran ist
    select c into v_col from generate_series(0, 6) c
     where (m.state->'board'->>c)::int = 0 order by random() limit 1;
    if v_col is not null then perform c4_apply(p_match, v_col); end if;
  end if;
end $$;

revoke all on all functions in schema private from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Öffentliche Funktionen (werden von der App aufgerufen)
-- ---------------------------------------------------------------------
create or replace function public.register(p_name text, p_emoji text, p_color text, p_pin text)
returns json language plpgsql security definer set search_path = public, private, extensions as $$
declare v_id uuid; v_token uuid; v_name text := btrim(p_name);
begin
  if char_length(v_name) < 2 or char_length(v_name) > 16 then raise exception 'name_length'; end if;
  if p_pin !~ '^[0-9]{4}$' then raise exception 'pin_format'; end if;
  if p_color !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'color_format'; end if;
  if p_emoji is null or char_length(p_emoji) = 0 or char_length(p_emoji) > 16 then raise exception 'emoji_format'; end if;
  if exists (select 1 from players where lower(name) = lower(v_name)) then raise exception 'name_taken'; end if;
  if exists (select 1 from players where emoji = p_emoji) then raise exception 'emoji_taken'; end if;
  if exists (select 1 from players where lower(color) = lower(p_color)) then raise exception 'color_taken'; end if;

  insert into players (name, emoji, color) values (v_name, p_emoji, upper(p_color)) returning id into v_id;
  insert into private.player_secrets (player_id, pin_hash) values (v_id, crypt(p_pin, gen_salt('bf')));
  insert into private.sessions (player_id) values (v_id) returning token into v_token;
  return json_build_object('token', v_token, 'player_id', v_id);
end $$;

create or replace function public.login(p_player uuid, p_pin text)
returns json language plpgsql security definer set search_path = public, private, extensions as $$
declare s private.player_secrets; v_token uuid;
begin
  select * into s from private.player_secrets where player_id = p_player for update;
  if s.player_id is null then raise exception 'unknown_player'; end if;
  if s.locked_until is not null and s.locked_until > now() then raise exception 'locked'; end if;
  if s.pin_hash <> crypt(p_pin, s.pin_hash) then
    update private.player_secrets
       set failed_attempts = failed_attempts + 1,
           locked_until = case when failed_attempts + 1 >= 5 then now() + interval '5 minutes' else null end
     where player_id = p_player;
    if s.failed_attempts + 1 >= 5 then
      update private.player_secrets set failed_attempts = 0 where player_id = p_player;
    end if;
    return json_build_object('error', 'wrong_pin');
  end if;
  update private.player_secrets set failed_attempts = 0, locked_until = null where player_id = p_player;
  insert into private.sessions (player_id) values (p_player) returning token into v_token;
  return json_build_object('token', v_token, 'player_id', p_player);
end $$;

create or replace function public.whoami(p_token uuid)
returns uuid language plpgsql security definer set search_path = public, private as $$
begin
  return (select player_id from private.sessions where token = p_token);
end $$;

create or replace function public.logout(p_token uuid)
returns void language sql security definer set search_path = public, private as $$
  delete from private.sessions where token = p_token;
$$;

create or replace function public.pair_status(p_token uuid, p_other uuid)
returns boolean language plpgsql security definer set search_path = public, private as $$
begin
  return private.pair_ranked(private.player_from_token(p_token), p_other);
end $$;

create or replace function public.send_challenge(p_token uuid, p_to uuid, p_game text)
returns uuid language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); v_id uuid;
begin
  if p_game not in ('connect4') then raise exception 'unknown_game'; end if;
  if p_to = me then raise exception 'self'; end if;
  if not exists (select 1 from players where id = p_to) then raise exception 'unknown_player'; end if;
  perform private.cleanup_stale();
  if private.is_busy(me) then raise exception 'you_busy'; end if;
  if private.is_busy(p_to) then raise exception 'opponent_busy'; end if;

  update challenges set status = 'cancelled' where from_player = me and status = 'pending';
  insert into challenges (from_player, to_player, game) values (me, p_to, p_game) returning id into v_id;
  return v_id;
end $$;

create or replace function public.cancel_challenge(p_token uuid, p_challenge uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token);
begin
  update challenges set status = 'cancelled'
   where id = p_challenge and from_player = me and status = 'pending';
end $$;

create or replace function public.respond_challenge(p_token uuid, p_challenge uuid, p_accept boolean)
returns uuid language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); ch challenges; v_match uuid; v_state jsonb;
begin
  select * into ch from challenges where id = p_challenge for update;
  if ch.id is null or ch.to_player <> me then raise exception 'unknown_challenge'; end if;
  if ch.status <> 'pending' or ch.created_at < now() - interval '40 seconds' then
    update challenges set status = 'cancelled' where id = p_challenge and status = 'pending';
    return null;
  end if;
  if not p_accept then
    update challenges set status = 'declined' where id = p_challenge;
    return null;
  end if;

  perform private.cleanup_stale();
  if private.is_busy(me) or private.is_busy(ch.from_player) then
    update challenges set status = 'cancelled' where id = p_challenge;
    return null;
  end if;

  v_state := jsonb_build_object('board', (select jsonb_agg(0) from generate_series(1, 42)), 'last', null);
  insert into matches (game, p1, p2, turn, turn_deadline, state, ranked)
  values (ch.game, ch.from_player, me,
          case when random() < 0.5 then ch.from_player else me end,
          now() + interval '25 seconds', v_state,
          private.pair_ranked(ch.from_player, me))
  returning id into v_match;

  update challenges set status = 'accepted', match_id = v_match where id = p_challenge;
  update challenges set status = 'cancelled'
   where status = 'pending' and id <> p_challenge
     and (from_player in (me, ch.from_player) or to_player in (me, ch.from_player));
  return v_match;
end $$;

-- Gibt das Spiel zurück, merkt sich "bin noch da", prüft Zeitlimits.
create or replace function public.check_match(p_token uuid, p_match uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

create or replace function public.c4_move(p_token uuid, p_match uuid, p_col int)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) then raise exception 'unknown_match'; end if;
  if p_col < 0 or p_col > 6 then raise exception 'bad_column'; end if;
  perform private.match_tick(p_match, me, false);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  if m.turn <> me then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'not_your_turn');
  end if;
  perform private.c4_apply(p_match, p_col);
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Serverzeit (damit Countdowns auf allen Handys gleich laufen)
create or replace function public.server_time()
returns timestamptz language sql stable as $$ select now() $$;

create or replace function public.surrender(p_token uuid, p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches;
begin
  select * into m from matches where id = p_match for update;
  if m.id is null or (m.p1 <> me and m.p2 <> me) then raise exception 'unknown_match'; end if;
  if m.status <> 'active' then return; end if;
  perform private.finish(p_match, case when m.p1 = me then m.p2 else m.p1 end, false, 'surrender');
end $$;

grant usage on schema public to anon, authenticated;
grant execute on function
  public.register(text, text, text, text), public.login(uuid, text), public.whoami(uuid),
  public.logout(uuid), public.pair_status(uuid, uuid), public.send_challenge(uuid, uuid, text),
  public.cancel_challenge(uuid, uuid), public.respond_challenge(uuid, uuid, boolean),
  public.check_match(uuid, uuid), public.c4_move(uuid, uuid, int), public.surrender(uuid, uuid),
  public.server_time()
to anon, authenticated;

-- Live-Updates für Spiele und Herausforderungen
do $$
begin
  begin alter publication supabase_realtime add table public.matches;    exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.challenges; exception when duplicate_object then null; end;
end $$;
