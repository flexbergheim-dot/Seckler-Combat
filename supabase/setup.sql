-- =====================================================================
-- Seckler Combat – Datenbank (Login, Lobby, Tabelle, 4 gewinnt, Schiffe versenken)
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

-- Schiffe versenken: die Flotten sind geheim (von außen nicht lesbar)
create table if not exists private.bs_fleets (
  match_id  uuid not null references public.matches(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  ships     jsonb not null,
  primary key (match_id, player_id)
);

-- ---------------------------------------------------------------------
-- Zugriffsrechte: Lesen ja, Schreiben nur über die Funktionen unten
-- ---------------------------------------------------------------------
alter table public.players    enable row level security;
alter table public.matches    enable row level security;
alter table public.challenges enable row level security;
alter table private.player_secrets enable row level security;
alter table private.sessions       enable row level security;
alter table private.bs_fleets      enable row level security;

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
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; v_fleets jsonb;
begin
  select * into m from matches where id = p_match;
  if m.game = 'battleship' then
    -- Am Ende werden beide Flotten aufgedeckt
    select coalesce(jsonb_object_agg(case when f.player_id = m.p1 then '1' else '2' end, f.ships), '{}'::jsonb)
      into v_fleets from private.bs_fleets f where f.match_id = p_match;
    m.state := jsonb_set(m.state, '{fleets}', v_fleets);
  end if;
  update matches
     set status = 'finished', winner = p_winner, is_draw = p_draw, end_reason = p_reason,
         finished_at = now(), turn = null, turn_deadline = null, state = m.state
   where id = p_match;
end $$;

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

-- Schiffe versenken: 8x8 Felder (0..63, Zeile = Feld / 8), Flotte 4-3-3-2-2,
-- Schiffe gerade, ohne Überlappung und ohne Berührung (auch nicht schräg).
create or replace function private.bs_valid(p_ships jsonb)
returns boolean language plpgsql immutable as $$
declare
  grid int[] := array_fill(0, array[64]);
  lens int[]; cells int[]; ship jsonb;
  k int; n int; j int; i int; r int; c int; dr int; dc int; nr int; nc int;
begin
  if p_ships is null or jsonb_typeof(p_ships) <> 'array' or jsonb_array_length(p_ships) <> 5 then return false; end if;
  for k in 0..4 loop
    if jsonb_typeof(p_ships->k) <> 'array' then return false; end if;
  end loop;
  select array_agg(jsonb_array_length(x.ship) order by jsonb_array_length(x.ship))
    into lens from jsonb_array_elements(p_ships) as x(ship);
  if lens <> array[2,2,3,3,4] then return false; end if;

  for k in 0..4 loop
    ship := p_ships->k;
    select array_agg(e.v::int order by e.v::int) into cells from jsonb_array_elements_text(ship) as e(v);
    n := array_length(cells, 1);
    if cells[1] < 0 or cells[n] > 63 then return false; end if;
    if cells[n] - cells[1] = n - 1 and cells[1] / 8 = cells[n] / 8 then
      for j in 2..n loop if cells[j] <> cells[1] + (j - 1) then return false; end if; end loop;
    else
      for j in 2..n loop if cells[j] <> cells[1] + 8 * (j - 1) then return false; end if; end loop;
    end if;
    for j in 1..n loop
      if grid[cells[j] + 1] <> 0 then return false; end if;
      grid[cells[j] + 1] := k + 1;
    end loop;
  end loop;

  for i in 0..63 loop
    if grid[i + 1] > 0 then
      r := i / 8; c := i % 8;
      for dr in -1..1 loop
        for dc in -1..1 loop
          nr := r + dr; nc := c + dc;
          if nr between 0 and 7 and nc between 0 and 7
             and grid[nr * 8 + nc + 1] > 0 and grid[nr * 8 + nc + 1] <> grid[i + 1] then
            return false;
          end if;
        end loop;
      end loop;
    end if;
  end loop;
  return true;
exception when others then
  return false;
end $$;

-- Zufällige gültige Flotte (wenn jemand die Zeit zum Setzen verpasst)
create or replace function private.bs_random_fleet()
returns jsonb language plpgsql volatile as $$
declare
  lens int[] := array[4,3,3,2,2];
  grid int[]; ships jsonb; cells int[];
  attempt int; t int; len int; j int; x int; r int; c int; dr int; dc int; nr int; nc int;
  horiz boolean; free boolean; placed boolean; ok boolean;
begin
  for attempt in 1..200 loop
    grid := array_fill(0, array[64]); ships := '[]'::jsonb; ok := true;
    foreach len in array lens loop
      placed := false;
      for t in 1..100 loop
        horiz := random() < 0.5;
        if horiz then r := floor(random() * 8)::int; c := floor(random() * (9 - len))::int;
        else          r := floor(random() * (9 - len))::int; c := floor(random() * 8)::int; end if;
        cells := array[]::int[];
        for j in 0..len - 1 loop
          cells := cells || (case when horiz then r * 8 + c + j else (r + j) * 8 + c end);
        end loop;
        free := true;
        foreach x in array cells loop
          for dr in -1..1 loop
            for dc in -1..1 loop
              nr := x / 8 + dr; nc := x % 8 + dc;
              if nr between 0 and 7 and nc between 0 and 7 and grid[nr * 8 + nc + 1] <> 0 then free := false; end if;
            end loop;
          end loop;
        end loop;
        if free then
          foreach x in array cells loop grid[x + 1] := 1; end loop;
          ships := ships || jsonb_build_array(to_jsonb(cells));
          placed := true;
          exit;
        end if;
      end loop;
      if not placed then ok := false; exit; end if;
    end loop;
    if ok then return ships; end if;
  end loop;
  raise exception 'fleet_failed';
end $$;

-- Felder, die Spieler n auf dem gegnerischen Meer schon kennt
-- (beschossen oder Wasser rund um versenkte Schiffe)
create or replace function private.bs_known(st jsonb, n text)
returns int[] language sql immutable as $$
  select coalesce(array_agg(distinct q.v), '{}'::int[]) from (
    select e.v::int as v from jsonb_array_elements_text(coalesce(st->('hits' || n), '[]'::jsonb)) as e(v)
    union all
    select e.v::int from jsonb_array_elements_text(coalesce(st->('miss' || n), '[]'::jsonb)) as e(v)
    union all
    select (sc.cell / 8 + dr) * 8 + (sc.cell % 8 + dc)
      from (select e.v::int as cell
              from jsonb_array_elements(coalesce(st->('sunk' || n), '[]'::jsonb)) as s(ship),
                   jsonb_array_elements_text(s.ship) as e(v)) sc,
           generate_series(-1, 1) as dr, generate_series(-1, 1) as dc
     where sc.cell / 8 + dr between 0 and 7 and sc.cell % 8 + dc between 0 and 7
  ) q;
$$;

-- Spieler n ist fertig mit Setzen; sind beide fertig, beginnt die Schlacht
create or replace function private.bs_set_ready(p_match uuid, n text)
returns void language plpgsql security definer set search_path = public, private as $$
declare st jsonb;
begin
  select state into st from matches where id = p_match;
  st := jsonb_set(st, array['ready' || n], 'true'::jsonb);
  st := jsonb_set(st, '{seq}', to_jsonb(coalesce((st->>'seq')::int, 0) + 1));
  if coalesce((st->>'ready1')::boolean, false) and coalesce((st->>'ready2')::boolean, false) then
    st := jsonb_set(st, '{phase}', '"battle"'::jsonb);
    update matches
       set state = st, turn = case when random() < 0.5 then p1 else p2 end,
           turn_deadline = now() + interval '20 seconds'
     where id = p_match;
  else
    update matches set state = st where id = p_match;
  end if;
end $$;

-- Schuss für den Spieler, der dran ist. Treffer = nochmal, daneben = Gegner ist dran.
create or replace function private.bs_shot(p_match uuid, p_cell int)
returns text language plpgsql security definer set search_path = public, private as $$
declare m matches; n text; target uuid; fleet jsonb; st jsonb; ship jsonb; hits jsonb;
        is_hit boolean; sunk boolean := false;
begin
  select * into m from matches where id = p_match;
  n := case when m.turn = m.p1 then '1' else '2' end;
  target := case when n = '1' then m.p2 else m.p1 end;
  select f.ships into fleet from private.bs_fleets f where f.match_id = p_match and f.player_id = target;
  st := m.state;

  select x.ship into ship from jsonb_array_elements(fleet) as x(ship) where x.ship @> to_jsonb(p_cell) limit 1;
  is_hit := ship is not null;
  if is_hit then
    hits := coalesce(st->('hits' || n), '[]'::jsonb) || jsonb_build_array(p_cell);
    st := jsonb_set(st, array['hits' || n], hits);
    if not exists (select 1 from jsonb_array_elements(ship) as e(cell) where not (hits @> e.cell)) then
      sunk := true;
      st := jsonb_set(st, array['sunk' || n], coalesce(st->('sunk' || n), '[]'::jsonb) || jsonb_build_array(ship));
    end if;
  else
    st := jsonb_set(st, array['miss' || n], coalesce(st->('miss' || n), '[]'::jsonb) || jsonb_build_array(p_cell));
  end if;
  st := jsonb_set(st, '{last}', jsonb_build_object('by', n::int, 'c', p_cell, 'hit', is_hit, 'sunk', sunk));
  st := jsonb_set(st, '{seq}', to_jsonb(coalesce((st->>'seq')::int, 0) + 1));

  if is_hit and jsonb_array_length(st->('hits' || n)) >= 14 then
    update matches set state = st where id = p_match;
    perform finish(p_match, m.turn, false, 'win');
    return 'win';
  end if;
  update matches
     set state = st,
         turn = case when is_hit then m.turn else target end,
         turn_deadline = now() + interval '20 seconds'
   where id = p_match;
  return case when sunk then 'sunk' when is_hit then 'hit' else 'miss' end;
end $$;

-- "Bin noch da"-Prüfung: merkt sich den Herzschlag, wertet Weggehen, macht ggf. den Zufallszug.
-- Beide länger als 3 Minuten weg -> abgebrochen (zählt nicht).
-- Einer länger als 60 Sekunden weg -> wer zuerst weg war, verliert.
create or replace function private.match_tick(p_match uuid, me uuid, p_autoplay boolean)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; my_old timestamptz; opp_seen timestamptz; opp uuid; v_col int; n text;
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

  if not p_autoplay or m.turn_deadline is null or m.turn_deadline >= now() - interval '1 second' then
    return;
  end if;
  -- Zeit abgelaufen:
  if m.game = 'connect4' then
    -- zufälliger Zug für den Spieler, der dran ist
    select c into v_col from generate_series(0, 6) c
     where (m.state->'board'->>c)::int = 0 order by random() limit 1;
    if v_col is not null then perform c4_apply(p_match, v_col); end if;
  elsif m.game = 'battleship' and m.state->>'phase' = 'setup' then
    -- wer seine Schiffe noch nicht gesetzt hat, bekommt eine zufällige Flotte
    if not coalesce((m.state->>'ready1')::boolean, false) then
      insert into private.bs_fleets (match_id, player_id, ships) values (p_match, m.p1, bs_random_fleet())
        on conflict (match_id, player_id) do nothing;
      perform bs_set_ready(p_match, '1');
    end if;
    if not coalesce((m.state->>'ready2')::boolean, false) then
      insert into private.bs_fleets (match_id, player_id, ships) values (p_match, m.p2, bs_random_fleet())
        on conflict (match_id, player_id) do nothing;
      perform bs_set_ready(p_match, '2');
    end if;
  elsif m.game = 'battleship' and m.turn is not null then
    -- zufälliger Schuss auf ein noch unbekanntes Feld
    n := case when m.turn = m.p1 then '1' else '2' end;
    select c into v_col from generate_series(0, 63) c
     where not (c = any(bs_known(m.state, n))) order by random() limit 1;
    if v_col is not null then perform bs_shot(p_match, v_col); end if;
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
  if p_game not in ('connect4', 'battleship') then raise exception 'unknown_game'; end if;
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
        v_turn uuid; v_deadline timestamptz;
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

  if ch.game = 'battleship' then
    -- erst 60 Sekunden Schiffe setzen (+ kurz Zeit zum Laden), dann beginnt die Schlacht
    v_state := jsonb_build_object('phase', 'setup', 'ready1', false, 'ready2', false,
      'hits1', '[]'::jsonb, 'miss1', '[]'::jsonb, 'sunk1', '[]'::jsonb,
      'hits2', '[]'::jsonb, 'miss2', '[]'::jsonb, 'sunk2', '[]'::jsonb,
      'last', null, 'seq', 0);
    v_turn := null;
    v_deadline := now() + interval '62 seconds';
  else
    v_state := jsonb_build_object('board', (select jsonb_agg(0) from generate_series(1, 42)), 'last', null);
    v_turn := case when random() < 0.5 then ch.from_player else me end;
    v_deadline := now() + interval '25 seconds';
  end if;
  insert into matches (game, p1, p2, turn, turn_deadline, state, ranked)
  values (ch.game, ch.from_player, me, v_turn, v_deadline, v_state,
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

-- Schiffe versenken: eigene Flotte abgeben
create or replace function public.bs_place(p_token uuid, p_match uuid, p_ships jsonb)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'battleship' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, false);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  if m.state->>'phase' <> 'setup' or coalesce((m.state->>('ready' || n))::boolean, false) then
    return json_build_object('match', row_to_json(m), 'now', now());
  end if;
  if not private.bs_valid(p_ships) then raise exception 'invalid_fleet'; end if;
  insert into private.bs_fleets (match_id, player_id, ships) values (p_match, me, p_ships)
    on conflict (match_id, player_id) do update set ships = excluded.ships;
  perform private.bs_set_ready(p_match, n);
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Schiffe versenken: schießen
create or replace function public.bs_shoot(p_token uuid, p_match uuid, p_cell int)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'battleship' then raise exception 'unknown_match'; end if;
  if p_cell is null or p_cell < 0 or p_cell > 63 then raise exception 'bad_cell'; end if;
  perform private.match_tick(p_match, me, false);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  if m.state->>'phase' <> 'battle' or m.turn is distinct from me then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'not_your_turn');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  if p_cell = any(private.bs_known(m.state, n)) then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'already_shot');
  end if;
  perform private.bs_shot(p_match, p_cell);
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Schiffe versenken: nur die EIGENE Flotte abrufen (z. B. nach dem Neuladen)
create or replace function public.bs_my_fleet(p_token uuid, p_match uuid)
returns jsonb language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token);
begin
  return (select f.ships from private.bs_fleets f where f.match_id = p_match and f.player_id = me);
end $$;

grant usage on schema public to anon, authenticated;
grant execute on function
  public.register(text, text, text, text), public.login(uuid, text), public.whoami(uuid),
  public.logout(uuid), public.pair_status(uuid, uuid), public.send_challenge(uuid, uuid, text),
  public.cancel_challenge(uuid, uuid), public.respond_challenge(uuid, uuid, boolean),
  public.check_match(uuid, uuid), public.c4_move(uuid, uuid, int), public.surrender(uuid, uuid),
  public.server_time(), public.bs_place(uuid, uuid, jsonb), public.bs_shoot(uuid, uuid, int),
  public.bs_my_fleet(uuid, uuid)
to anon, authenticated;

-- Live-Updates für Spiele und Herausforderungen
do $$
begin
  begin alter publication supabase_realtime add table public.matches;    exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.challenges; exception when duplicate_object then null; end;
end $$;
