-- =====================================================================
-- Seckler Combat – Datenbank (Login, Lobby, Tabelle, 4 gewinnt, Schiffe versenken, Quiz-Duell)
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

-- Quiz-Duell: Fragen, die Runden eines Spiels (mit den Antworten, geheim bis zur Auflösung)
-- und wer welche Frage schon hatte (damit sich wenig wiederholt)
create table if not exists private.quiz_questions (
  id     int primary key,
  cat    text not null,
  q      text not null,
  a      text[] not null,              -- a[1] ist richtig, a[2..4] sind falsch
  fact   text not null default '',
  active boolean not null default true
);
create table if not exists private.quiz_rounds (
  match_id    uuid not null references public.matches(id) on delete cascade,
  qi          int not null,             -- 0..6
  question_id int not null,
  perm        int[] not null,           -- Antwort an Stelle k ist a[perm[k]]
  c1          int,                      -- gewählte Stelle (0..3) von Spieler 1
  c2          int,                      -- … von Spieler 2
  primary key (match_id, qi)
);
create table if not exists private.quiz_seen (
  player_id   uuid not null references public.players(id) on delete cascade,
  question_id int not null,
  seen_at     timestamptz not null default now(),
  primary key (player_id, question_id)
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
alter table private.quiz_questions enable row level security;
alter table private.quiz_rounds    enable row level security;
alter table private.quiz_seen      enable row level security;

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
declare m matches; v_fleets jsonb; r private.quiz_rounds; qq private.quiz_questions;
begin
  select * into m from matches where id = p_match;
  if m.game = 'battleship' then
    -- Am Ende werden beide Flotten aufgedeckt
    select coalesce(jsonb_object_agg(case when f.player_id = m.p1 then '1' else '2' end, f.ships), '{}'::jsonb)
      into v_fleets from private.bs_fleets f where f.match_id = p_match;
    m.state := jsonb_set(m.state, '{fleets}', v_fleets);
  elsif m.game = 'quiz' and m.state->>'phase' = 'question' then
    -- Endet das Quiz mitten in einer Frage (Aufgeben/Weggehen), wird ihre Lösung trotzdem gezeigt
    select * into r from private.quiz_rounds where match_id = p_match and qi = (m.state->>'qi')::int;
    select * into qq from private.quiz_questions where id = r.question_id;
    if r.match_id is not null then
      m.state := m.state || jsonb_build_object('phase', 'over',
        'hist', coalesce(m.state->'hist', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
          'cat', m.state->'cat', 'q', m.state->'q', 'a', m.state->'a',
          'ok', array_position(r.perm, 1) - 1, 'c1', r.c1, 'c2', r.c2,
          'fact', coalesce(qq.fact, ''), 'cut', true)));
    end if;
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

-- Quiz: die 4 Antworten in zufälliger Reihenfolge (Stelle k zeigt Antwort a[perm[k]])
create or replace function private.quiz_shuffle()
returns int[] language plpgsql volatile as $$
begin
  return (select array_agg(k order by random()) from generate_series(1, 4) k);
end $$;

-- Quiz: 7 Fragen für ein Spiel auswählen. Bevorzugt Fragen, die keiner der beiden schon hatte,
-- dann die, die am längsten her sind – und möglichst aus verschiedenen Themen.
create or replace function private.quiz_setup(p_match uuid, p_a uuid, p_b uuid)
returns int language plpgsql security definer set search_path = public, private as $$
declare n int;
begin
  with c as (
    select q.id, q.cat,
           (s1.player_id is not null)::int + (s2.player_id is not null)::int as seen,
           greatest(coalesce(s1.seen_at, '-infinity'::timestamptz),
                    coalesce(s2.seen_at, '-infinity'::timestamptz)) as last_seen,
           random() as r
      from private.quiz_questions q
      left join private.quiz_seen s1 on s1.question_id = q.id and s1.player_id = p_a
      left join private.quiz_seen s2 on s2.question_id = q.id and s2.player_id = p_b
     where q.active
  ), ranked as (
    select id, seen, last_seen, r,
           row_number() over (partition by cat order by seen, last_seen, r) as rn
      from c
  ), pick as (
    select id from ranked order by seen, rn, last_seen, r limit 7
  )
  insert into private.quiz_rounds (match_id, qi, question_id, perm)
  select p_match, (row_number() over (order by random()))::int - 1, id, private.quiz_shuffle()
    from pick;
  get diagnostics n = row_count;
  return n;
end $$;

-- Quiz: Frage Nr. p_qi zeigen (15 Sekunden). Die richtige Antwort bleibt geheim.
create or replace function private.quiz_open(p_match uuid, p_qi int)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; r private.quiz_rounds; qq private.quiz_questions;
begin
  select * into m from matches where id = p_match;
  select * into r from private.quiz_rounds where match_id = p_match and qi = p_qi;
  select * into qq from private.quiz_questions where id = r.question_id;
  if r.match_id is null or qq.id is null then return; end if;
  update matches
     set state = m.state || jsonb_build_object(
           'phase', 'question', 'qi', p_qi, 'cat', qq.cat, 'q', qq.q,
           'a', (select jsonb_agg(qq.a[u.k] order by u.ord) from unnest(r.perm) with ordinality as u(k, ord)),
           'done1', false, 'done2', false,
           'seq', coalesce((m.state->>'seq')::int, 0) + 1),
         turn_deadline = now() + interval '15 seconds'
   where id = p_match;
  insert into private.quiz_seen (player_id, question_id, seen_at)
  values (m.p1, qq.id, now()), (m.p2, qq.id, now())
  on conflict (player_id, question_id) do update set seen_at = excluded.seen_at;
end $$;

-- Quiz: Auflösung der aktuellen Frage (8 Sekunden): richtige Antwort, wer was getippt hat, Fakt, Punkte
create or replace function private.quiz_reveal(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; st jsonb; r private.quiz_rounds; qq private.quiz_questions; ok int;
begin
  select * into m from matches where id = p_match;
  st := m.state;
  if st->>'phase' is distinct from 'question' then return; end if;
  select * into r from private.quiz_rounds where match_id = p_match and qi = (st->>'qi')::int;
  if r.match_id is null then return; end if;
  select * into qq from private.quiz_questions where id = r.question_id;
  ok := array_position(r.perm, 1) - 1;
  st := st || jsonb_build_object(
    'phase', 'reveal',
    'score1', coalesce((st->>'score1')::int, 0) + case when r.c1 = ok then 1 else 0 end,
    'score2', coalesce((st->>'score2')::int, 0) + case when r.c2 = ok then 1 else 0 end,
    'hist', coalesce(st->'hist', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
      'cat', st->'cat', 'q', st->'q', 'a', st->'a', 'ok', ok, 'c1', r.c1, 'c2', r.c2,
      'fact', coalesce(qq.fact, ''))),
    'seq', coalesce((st->>'seq')::int, 0) + 1);
  update matches set state = st, turn_deadline = now() + interval '8 seconds' where id = p_match;
end $$;

-- Quiz: nächste Frage – oder Ende. Mehr richtige Antworten gewinnt, Gleichstand = Unentschieden.
create or replace function private.quiz_advance(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; nxt int; s1 int; s2 int;
begin
  select * into m from matches where id = p_match;
  if m.state->>'phase' not in ('intro', 'reveal') then return; end if;
  nxt := coalesce((m.state->>'qi')::int, -1) + 1;
  if nxt < coalesce((m.state->>'total')::int, 7)
     and exists (select 1 from private.quiz_rounds where match_id = p_match and qi = nxt) then
    perform quiz_open(p_match, nxt);
    return;
  end if;
  s1 := coalesce((m.state->>'score1')::int, 0);
  s2 := coalesce((m.state->>'score2')::int, 0);
  if s1 > s2 then perform finish(p_match, m.p1, false, 'win');
  elsif s2 > s1 then perform finish(p_match, m.p2, false, 'win');
  else perform finish(p_match, null, true, 'draw');
  end if;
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
  elsif m.game = 'quiz' then
    -- Frage vorbei (keine Antwort = falsch) -> Auflösung; Countdown/Auflösung vorbei -> weiter
    if m.state->>'phase' = 'question' then perform quiz_reveal(p_match);
    else perform quiz_advance(p_match);
    end if;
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
  if p_game not in ('connect4', 'battleship', 'quiz') then raise exception 'unknown_game'; end if;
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
        v_turn uuid; v_deadline timestamptz; v_n int;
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
  elsif ch.game = 'quiz' then
    -- kurzer Countdown (+ Zeit zum Laden), dann 7 Fragen mit je 15 Sekunden
    v_state := jsonb_build_object('phase', 'intro', 'qi', -1, 'total', 7, 'score1', 0, 'score2', 0,
      'done1', false, 'done2', false, 'hist', '[]'::jsonb, 'seq', 0);
    v_turn := null;
    v_deadline := now() + interval '7 seconds';
  else
    v_state := jsonb_build_object('board', (select jsonb_agg(0) from generate_series(1, 42)), 'last', null);
    v_turn := case when random() < 0.5 then ch.from_player else me end;
    v_deadline := now() + interval '25 seconds';
  end if;
  insert into matches (game, p1, p2, turn, turn_deadline, state, ranked)
  values (ch.game, ch.from_player, me, v_turn, v_deadline, v_state,
          private.pair_ranked(ch.from_player, me))
  returning id into v_match;
  if ch.game = 'quiz' then
    v_n := private.quiz_setup(v_match, ch.from_player, me);
    if v_n < 1 then raise exception 'quiz_unavailable'; end if;
    update matches set state = state || jsonb_build_object('total', v_n) where id = v_match;
  end if;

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

-- Quiz-Duell: Antwort auf Frage Nr. p_qi abgeben (p_choice = Stelle 0..3)
create or replace function public.quiz_answer(p_token uuid, p_match uuid, p_qi int, p_choice int)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'quiz' then raise exception 'unknown_match'; end if;
  if p_choice is null or p_choice < 0 or p_choice > 3 then raise exception 'bad_answer'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  if m.state->>'phase' <> 'question' or (m.state->>'qi')::int is distinct from p_qi then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'too_late');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  if coalesce((m.state->>('done' || n))::boolean, false) then
    return json_build_object('match', row_to_json(m), 'now', now());
  end if;
  if n = '1' then update private.quiz_rounds set c1 = p_choice where match_id = p_match and qi = p_qi;
  else            update private.quiz_rounds set c2 = p_choice where match_id = p_match and qi = p_qi; end if;
  update matches
     set state = state || jsonb_build_object('done' || n, true, 'seq', coalesce((state->>'seq')::int, 0) + 1)
   where id = p_match
  returning * into m;
  if coalesce((m.state->>'done1')::boolean, false) and coalesce((m.state->>'done2')::boolean, false) then
    perform private.quiz_reveal(p_match);   -- beide haben geantwortet -> sofort auflösen
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

grant usage on schema public to anon, authenticated;
grant execute on function
  public.register(text, text, text, text), public.login(uuid, text), public.whoami(uuid),
  public.logout(uuid), public.pair_status(uuid, uuid), public.send_challenge(uuid, uuid, text),
  public.cancel_challenge(uuid, uuid), public.respond_challenge(uuid, uuid, boolean),
  public.check_match(uuid, uuid), public.c4_move(uuid, uuid, int), public.surrender(uuid, uuid),
  public.server_time(), public.bs_place(uuid, uuid, jsonb), public.bs_shoot(uuid, uuid, int),
  public.bs_my_fleet(uuid, uuid), public.quiz_answer(uuid, uuid, int, int)
to anon, authenticated;

-- Live-Updates für Spiele und Herausforderungen
do $$
begin
  begin alter publication supabase_realtime add table public.matches;    exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.challenges; exception when duplicate_object then null; end;
end $$;

-- >>> Quiz-Fragen ---------------------------------------------------------
-- Absichtlich unlesbar codiert, damit niemand vorher die Antworten sieht.
-- Inhalt: Base64 von JSON [{id, cat, q, a: [richtig, falsch, falsch, falsch], fact}]
-- Fragen, die hier nicht mehr vorkommen, werden abgeschaltet (nicht gelöscht).
with src as (
  select (x->>'id')::int as id, x->>'cat' as cat, x->>'q' as q, x->>'fact' as fact,
         array(select e from jsonb_array_elements_text(x->'a') with ordinality as t(e, n) order by n) as a
    from jsonb_array_elements(convert_from(decode('
W3siaWQiOjEwMSwiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsIFByb3plbnQgdm9uIG5vcm1hbGVtIFN0dWhsZ2FuZyBpc3QgV2Fz
c2VyPyIsImEiOlsiRXR3YSA3NSAlIiwiRXR3YSAyNSAlIiwiRXR3YSA1MCAlIiwiRXR3YSA5NSAlIl0sImZhY3QiOiJEZXIgUmVz
dCBiZXN0ZWh0IHZvciBhbGxlbSBhdXMgQmFrdGVyaWVuLCB1bnZlcmRhdWxpY2hlbiBCYWxsYXN0c3RvZmZlbiwgRmV0dGVuIHVu
ZCBhYmdlc3RvcmJlbmVuIFplbGxlbi4ifSx7ImlkIjoxMDIsImNhdCI6ImtsbyIsInEiOiJXb2hlciBrb21tdCBkaWUgYnJhdW5l
IEZhcmJlIHZvbiBLb3Q/IiwiYSI6WyJWb24gYWJnZWJhdXRlbSBCbHV0ZmFyYnN0b2ZmIiwiVm9uIEVpc2VuIGF1cyBkZXIgTmFo
cnVuZyIsIlZvbiBNZWxhbmluIGF1cyBkZXIgRGFybXdhbmQiLCJWb24gS2FmZmVlLCBLYWthbyAmIENvLiJdLCJmYWN0IjoiQWx0
ZSByb3RlIEJsdXRrw7ZycGVyY2hlbiB3ZXJkZW4genUgQmlsaXJ1YmluIGFiZ2ViYXV0LCBkYXMgw7xiZXIgZGllIEdhbGxlIGlu
IGRlbiBEYXJtIGdlbGFuZ3QuIEJha3RlcmllbiBtYWNoZW4gZGFyYXVzIFN0ZXJjb2JpbGluIOKAkyB1bmQgZGFzIGbDpHJidCBi
cmF1bi4ifSx7ImlkIjoxMDMsImNhdCI6ImtsbyIsInEiOiJXaWUgdmllbGUgU3R1aGwtVHlwZW4gdW50ZXJzY2hlaWRldCBkaWUg
bWVkaXppbmlzY2hlIOKAnkJyaXN0b2wtU3R1aGxmb3JtZW4tU2thbGHigJw/IiwiYSI6WyI3IiwiMyIsIjUiLCIxMiJdLCJmYWN0
IjoiVm9uIFR5cCAxIChoYXJ0ZSBLw7xnZWxjaGVuKSBiaXMgVHlwIDcgKGdhbnogZmzDvHNzaWcpLiBBbHMgaWRlYWwgZ2VsdGVu
IFR5cCAzIHVuZCA0IOKAkyB3dXJzdGbDtnJtaWcgdW5kIGVoZXIgZ2xhdHQuIn0seyJpZCI6MTA0LCJjYXQiOiJrbG8iLCJxIjoi
V2llIG9mdCBwdXBzdCBlaW4gZ2VzdW5kZXIgTWVuc2NoIGltIFNjaG5pdHQgcHJvIFRhZz8iLCJhIjpbIkV0d2EgMTAtIGJpcyAy
MC1tYWwiLCJFdHdhIDEtIGJpcyAyLW1hbCIsIkV0d2EgNTAtIGJpcyA2MC1tYWwiLCLDnGJlciAxMDAtbWFsIl0sImZhY3QiOiJE
YWJlaSBrb21tdCBldHdhIGVpbiBoYWxiZXIgYmlzIGVpbiBnYW56ZXIgTGl0ZXIgR2FzIHp1c2FtbWVuIOKAkyBnYW56IG5vcm1h
bCB1bmQgZ2VzdW5kLiJ9LHsiaWQiOjEwNSwiY2F0Ijoia2xvIiwicSI6IldlbGNoZXMgR2FzIHNvcmd0IGRhZsO8ciwgZGFzcyBQ
dXBzZSBzdGlua2VuPyIsImEiOlsiU2Nod2VmZWx3YXNzZXJzdG9mZiAmIENvLiIsIk1ldGhhbiIsIktvaGxlbmRpb3hpZCIsIlN0
aWNrc3RvZmYiXSwiZmFjdCI6IkRlciBHcm/Dn3RlaWwgZWluZXMgUHVwc2VzIGlzdCBnZXJ1Y2hsb3M6IFN0aWNrc3RvZmYsIFdh
c3NlcnN0b2ZmLCBLb2hsZW5kaW94aWQgdW5kIGJlaSBtYW5jaGVuIE1lbnNjaGVuIE1ldGhhbi4gRGVuIEdlc3RhbmsgbWFjaGVu
IHdpbnppZ2UgTWVuZ2VuIFNjaHdlZmVsdmVyYmluZHVuZ2VuLiJ9LHsiaWQiOjEwNiwiY2F0Ijoia2xvIiwicSI6IldhcnVtIHJp
ZWNodCBVcmluIG5hY2ggZGVtIFNwYXJnZWxlc3NlbiBvZnQgc3RyZW5nPyIsImEiOlsiRWluIEluaGFsdHNzdG9mZiB3aXJkIHp1
IFNjaHdlZmVsc3RvZmZlbiIsIlNwYXJnZWwgZW50aMOkbHQgQW1tb25pYWsiLCJTcGFyZ2VsIHJlaXp0IGRpZSBCbGFzZSIsIldl
Z2VuIGRlciBTYXVjZSBob2xsYW5kYWlzZSJdLCJmYWN0IjoiRGllIEFzcGFyYWd1c2luc8OkdXJlIGltIFNwYXJnZWwgd2lyZCB6
dSBmbMO8Y2h0aWdlbiBTY2h3ZWZlbHZlcmJpbmR1bmdlbiBhYmdlYmF1dC4gSW4gZWluZXIgZ3Jvw59lbiBTdHVkaWUgKDIwMTYp
IGtvbm50ZW4gYWJlciBydW5kIDYwIFByb3plbnQgZGVyIFRlaWxuZWhtZXIgZGVuIEdlcnVjaCBnYXIgbmljaHQgd2Focm5laG1l
bi4ifSx7ImlkIjoxMDcsImNhdCI6ImtsbyIsInEiOiJXaWUgaGVpw590IGVzLCB3ZW5uIG1hbiBuaWNodCBwaW5rZWxuIGthbm4s
IHNvYmFsZCBhbmRlcmUgaW4gZGVyIE7DpGhlIHNpbmQ/IiwiYSI6WyJQYXJ1cmVzaXMiLCJFbnVyZXNpcyIsIkR5c3VyaWUiLCJQ
b2x5dXJpZSJdLCJmYWN0IjoiQXVjaCDigJ5zY2jDvGNodGVybmUgQmxhc2XigJwgZ2VuYW5udDsgc2llIGdpbHQgYWxzIEZvcm0g
ZGVyIHNvemlhbGVuIEFuZ3N0LiBFbnVyZXNpcyBoZWnDn3Qgw7xicmlnZW5zIEJldHRuw6Rzc2VuLiJ9LHsiaWQiOjEwOCwiY2F0
Ijoia2xvIiwicSI6IldhcyBpc3QgZWluIOKAnkJvcmJvcnlnbXVz4oCcPyIsImEiOlsiTGF1dGVzIE1hZ2VuLSB1bmQgRGFybWtu
dXJyZW4iLCJFaW4gYmVzb25kZXJzIGxhdXRlciBQdXBzIiwiRWluIFNjaGx1Y2thdWYtQW5mYWxsIiwiRWluIGJlc29uZGVycyBn
cm/Dn2VyIFBvcGVsIl0sImZhY3QiOiJEYXMgR3J1bW1lbG4gZW50c3RlaHQsIHdlbm4gZGVyIERhcm0gR2FzIHVuZCBGbMO8c3Np
Z2tlaXQgd2VpdGVyc2NoaWVidC4gRGFzIHBhc3NpZXJ0IGF1Y2ggbWl0IHZvbGxlbSBCYXVjaCDigJMgbnVyIGjDtnJ0IG1hbiBl
cyBkYW5uIHdlbmlnZXIuIn0seyJpZCI6MTA5LCJjYXQiOiJrbG8iLCJxIjoiV2llIGhlacOfdCBkYXMgRXNzZW4gdm9uIFBvcGVs
biBpbiBkZXIgRmFjaHNwcmFjaGU/IiwiYSI6WyJNdWtvcGhhZ2llIiwiS29wcm9waGFnaWUiLCJPbnljaG9waGFnaWUiLCJSaGlu
b3RpbGxleG9tYW5pZSJdLCJmYWN0IjoiS29wcm9waGFnaWUgaXN0IGRhcyBGcmVzc2VuIHZvbiBLb3QsIE9ueWNob3BoYWdpZSBk
YXMgTsOkZ2Vsa2F1ZW4g4oCTIHVuZCBSaGlub3RpbGxleG9tYW5pZSBkYXMgendhbmdoYWZ0ZSBOYXNlYm9ocmVuLiJ9LHsiaWQi
OjExMCwiY2F0Ijoia2xvIiwicSI6Ik9iIE9ocmVuc2NobWFseiB0cm9ja2VuLWtyw7xtZWxpZyBvZGVyIGZldWNodC1rbGVicmln
IGlzdCwgYmVzdGltbXQgdm9yIGFsbGVtIOKApiIsImEiOlsi4oCmIGVpbiBlaW56ZWxuZXMgR2VuIiwi4oCmIGRpZSBFcm7DpGhy
dW5nIiwi4oCmIHdpZSBvZnQgbWFuIGRpZSBPaHJlbiBwdXR6dCIsIuKApiBkYXMgS2xpbWEiXSwiZmFjdCI6IkRhcyBHZW4gQUJD
QzExIGVudHNjaGVpZGV0OiBJbiBPc3Rhc2llbiBpc3QgdHJvY2tlbmVzIE9ocmVuc2NobWFseiBow6R1ZmlnLCBpbiBFdXJvcGEg
dW5kIEFmcmlrYSBkYXMgZmV1Y2h0ZS4gRGFzc2VsYmUgR2VuIGJlZWluZmx1c3N0IGF1Y2ggZGVuIEFjaHNlbGdlcnVjaC4ifSx7
ImlkIjoxMTEsImNhdCI6ImtsbyIsInEiOiJNYW5jaGUgTWVuc2NoZW4gbcO8c3NlbiBuaWVzZW4sIHdlbm4gc2llIHBsw7Z0emxp
Y2ggaW4gaGVsbGVzIExpY2h0IHNjaGF1ZW4uIFdpZSBoZWnDn3QgZGFzPyIsImEiOlsiUGhvdGlzY2hlciBOaWVzcmVmbGV4Iiwi
TGljaHRhbGxlcmdpZSIsIlNvbm5lbnNjaG51cGZlbiIsIkhlbGlvcGhvYmllIl0sImZhY3QiOiJFciBpc3QgZXJibGljaCB1bmQg
YmV0cmlmZnQgU2Now6R0enVuZ2VuIHp1Zm9sZ2UgZXR3YSAxOCBiaXMgMzUgUHJvemVudCBkZXIgTWVuc2NoZW4uIEF1ZiBFbmds
aXNjaCBoZWnDn3QgZXIgYXVjaCDigJ5BQ0hPTy1TeW5kcm9t4oCcLiJ9LHsiaWQiOjExMiwiY2F0Ijoia2xvIiwicSI6IldhY2hz
ZW4gSGFhcmUgdW5kIE7DpGdlbCBuYWNoIGRlbSBUb2Qgd2VpdGVyPyIsImEiOlsiTmVpbiwgZGllIEhhdXQgemllaHQgc2ljaCB6
dXLDvGNrIiwiSmEsIG5vY2ggZXR3YSBkcmVpIFRhZ2UiLCJKYSwgYWJlciBudXIgZGllIE7DpGdlbCIsIkphLCBub2NoIGV0d2Eg
ZWluZSBXb2NoZSJdLCJmYWN0IjoiRGllIEhhdXQgdHJvY2tuZXQgYXVzIHVuZCBzY2hydW1wZnQg4oCTIGRhZHVyY2ggd2lya2Vu
IEhhYXJlIHVuZCBOw6RnZWwgbMOkbmdlci4gV2FjaHNlbiBrw7ZubmVuIHNpZSBuaWNodCBtZWhyLCBkZW5uIGRhZsO8ciBicmF1
Y2h0IGVzIGxlYmVuZGUgWmVsbGVuLiJ9LHsiaWQiOjExMywiY2F0Ijoia2xvIiwicSI6IldlbGNoZXIgaXN0IGRlciBncsO2w590
ZSBNdXNrZWwgZGVzIE1lbnNjaGVuPyIsImEiOlsiRGVyIGdyb8OfZSBHZXPDpMOfbXVza2VsIiwiRGVyIEJpemVwcyIsIkRlciBI
ZXJ6bXVza2VsIiwiRGllIFp1bmdlIl0sImZhY3QiOiJEZXIgZ3Jvw59lIEdlc8Okw59tdXNrZWwgKEdsdXRldXMgbWF4aW11cykg
aMOkbHQgdW5zIGF1ZnJlY2h0IHVuZCBoaWxmdCBiZWltIEdlaGVuLCBUcmVwcGVuc3RlaWdlbiB1bmQgQXVmc3RlaGVuLiJ9LHsi
aWQiOjExNCwiY2F0Ijoia2xvIiwicSI6IldvIHNpdHp0IGRlciBrbGVpbnN0ZSBLbm9jaGVuIGRlcyBNZW5zY2hlbj8iLCJhIjpb
IkltIE9ociIsIkltIGtsZWluZW4gWmVoIiwiSW4gZGVyIE5hc2UiLCJJbSBrbGVpbmVuIEZpbmdlciJdLCJmYWN0IjoiRGVyIFN0
ZWlnYsO8Z2VsIGltIE1pdHRlbG9ociBpc3QgbnVyIHJ1bmQgMyBNaWxsaW1ldGVyIGdyb8OfLiBFciDDvGJlcnRyw6RndCBkZW4g
U2NoYWxsIHdlaXRlciBhbnMgSW5uZW5vaHIuIn0seyJpZCI6MTE1LCJjYXQiOiJrbG8iLCJxIjoiV2llIG9mdCBzY2hsw6RndCBl
aW4gbWVuc2NobGljaGVzIEhlcnogdW5nZWbDpGhyIHBybyBUYWc/IiwiYSI6WyJSdW5kIDEwMC4wMDAtbWFsIiwiUnVuZCAxMC4w
MDAtbWFsIiwiUnVuZCAzMC4wMDAtbWFsIiwiUnVuZCAxIE1pbGxpb24gTWFsIl0sImZhY3QiOiJCZWkgNzAgU2NobMOkZ2VuIHBy
byBNaW51dGUgc2luZCBkYXMgZ3V0IDEwMC4wMDAgYW0gVGFnIOKAkyBpbiA4MCBKYWhyZW4gcnVuZCAzIE1pbGxpYXJkZW4uIn0s
eyJpZCI6MTE2LCJjYXQiOiJrbG8iLCJxIjoiV2llIHJpZWNodCBmcmlzY2hlciBTY2h3ZWnDnz8iLCJhIjpbIlByYWt0aXNjaCBn
YXIgbmljaHQiLCJTdGFyayBuYWNoIFp3aWViZWxuIiwiTmFjaCBFc3NpZyIsIk5hY2ggQW1tb25pYWsiXSwiZmFjdCI6IkRlciB0
eXBpc2NoZSBTY2h3ZWnDn2dlcnVjaCBlbnRzdGVodCBlcnN0LCB3ZW5uIEJha3RlcmllbiBhdWYgZGVyIEhhdXQgYmVzdGltbXRl
IEJlc3RhbmR0ZWlsZSB6ZXJzZXR6ZW4uIn0seyJpZCI6MTE3LCJjYXQiOiJrbG8iLCJxIjoiV2FydW0ga2FubiBtYW4gc2ljaCBu
aWNodCBzZWxic3Qga2l0emVsbj8iLCJhIjpbIkRhcyBHZWhpcm4gc2FndCBkaWUgQmVyw7xocnVuZyB2b3JhdXMiLCJEaWUgZWln
ZW5lbiBGaW5nZXIgc2luZCB6dSB3YXJtIiwiTWFuIGRyw7xja3QgenUgZmVzdCIsIkRpZSBIYXV0IGlzdCBkYWbDvHIgenUgZGlj
ayJdLCJmYWN0IjoiVm9yIGFsbGVtIGRhcyBLbGVpbmhpcm4gYmVyZWNobmV0IHZvcmhlciwgd2llIHNpY2ggZGllIGVpZ2VuZSBC
ZXdlZ3VuZyBhbmbDvGhsdCwgdW5kIGTDpG1wZnQgZGllIFJlYWt0aW9uLiBNaXQgZWluZW0gbGVpY2h0IHZlcnrDtmdlcnRlbiBS
b2JvdGVyYXJtIGtsYXBwdGUgZXMgaW4gVmVyc3VjaGVuIGJlc3Nlci4ifSx7ImlkIjoxMTgsImNhdCI6ImtsbyIsInEiOiJXYXMg
cGFzc2llcnQgbWl0IHZlcnNjaGx1Y2t0ZW0gS2F1Z3VtbWk/IiwiYSI6WyJFciB3aXJkIGdhbnogbm9ybWFsIGF1c2dlc2NoaWVk
ZW4iLCJFciBibGVpYnQgNyBKYWhyZSBpbSBNYWdlbiIsIkVyIGzDtnN0IHNpY2ggaW4gTWFnZW5zw6R1cmUgYXVmIiwiRXIga2xl
YnQgYW0gRGFybSBmZXN0Il0sImZhY3QiOiJLYXVndW1taSB3aXJkIHp3YXIgbmljaHQgdmVyZGF1dCwgd2FuZGVydCBhYmVyIGVp
bmZhY2ggZHVyY2ggZGVuIERhcm0uIE51ciBzZWhyIGdyb8OfZSBNZW5nZW4gYXVmIGVpbm1hbCBrw7ZubmVuIHp1bSBQcm9ibGVt
IHdlcmRlbi4ifSx7ImlkIjoxMTksImNhdCI6ImtsbyIsInEiOiJXaWUgbGFuZ2UgYnJhdWNodCBFc3NlbiB1bmdlZsOkaHIgdm9t
IE11bmQgYmlzIHp1bSBBdXNnYW5nPyIsImEiOlsiTWVpc3QgMSBiaXMgMyBUYWdlIiwiRXR3YSAyIFN0dW5kZW4iLCJFdHdhIDMw
IE1pbnV0ZW4iLCJFdHdhIDIgV29jaGVuIl0sImZhY3QiOiJEaWUgbWVpc3RlIFplaXQgdmVyYnJpbmd0IGRlciBOYWhydW5nc2Jy
ZWkgaW0gRGlja2Rhcm0uIFdpZSBsYW5nZSBlcyBnZW5hdSBkYXVlcnQsIGlzdCB2b24gTWVuc2NoIHp1IE1lbnNjaCBzZWhyIHZl
cnNjaGllZGVuLiJ9LHsiaWQiOjEyMCwiY2F0Ijoia2xvIiwicSI6IldhcnVtIGZpbmRldCBtYW4gTWFpc2vDtnJuZXIgb2Z0IGZh
c3QgaGVpbCBpbSBTdHVobCB3aWVkZXI/IiwiYSI6WyJJaHJlIEjDvGxsZSBpc3QgdW52ZXJkYXVsaWNoIiwiTWFpcyBlbnRow6Rs
dCBrZWluZSBOw6RocnN0b2ZmZSIsIlNpZSBzaW5kIG1pdCBXYWNocyDDvGJlcnpvZ2VuIiwiTWFnZW5zw6R1cmUgbMO2c3Qgbmlj
aHRzIEdlbGJlcyJdLCJmYWN0IjoiRGllIEjDvGxsZSBiZXN0ZWh0IGF1cyBaZWxsdWxvc2UsIGRpZSB3aXIgbmljaHQgdmVyZGF1
ZW4ga8O2bm5lbi4gRGFzIElubmVyZSB3aXJkIGFiZXIgdmVyd2VydGV0IOKAkyB3YXMgbWFuIHNpZWh0LCBpc3Qgb2Z0IG51ciBk
aWUgbGVlcmUgSMO8bGxlLiJ9LHsiaWQiOjEyMSwiY2F0Ijoia2xvIiwicSI6Ik5hY2ggd2VsY2hlbSBHZW3DvHNlIGthbm4gVXJp
biBoYXJtbG9zIHJvdCB3ZXJkZW4/IiwiYSI6WyJSb3RlIEJldGUiLCJSb3Rrb2hsIiwiVG9tYXRlbiIsIlJhZGllc2NoZW4iXSwi
ZmFjdCI6IkRhcyBuZW5udCBtYW4gQmVldHVyaWUuIFNpZSBiZXRyaWZmdCBldHdhIDEwIGJpcyAxNCBQcm96ZW50IGRlciBNZW5z
Y2hlbiB1bmQgdHJpdHQgYmVpIEVpc2VubWFuZ2VsIGjDpHVmaWdlciBhdWYuIn0seyJpZCI6MTIyLCJjYXQiOiJrbG8iLCJxIjoi
V29nZWdlbiBoaWxmdCBlaW5lIOKAnlN0dWhsdHJhbnNwbGFudGF0aW9u4oCcIG5hY2h3ZWlzbGljaD8iLCJhIjpbIkdlZ2VuIGhh
cnRuw6Rja2lnZSBEYXJtaW5mZWt0aW9uZW4iLCJHZWdlbiBIYWFyYXVzZmFsbCIsIkdlZ2VuIEt1cnpzaWNodGlna2VpdCIsIkdl
Z2VuIFNjaG5hcmNoZW4iXSwiZmFjdCI6IkJlaSB3aWVkZXJrZWhyZW5kZW4gSW5mZWt0aW9uZW4gbWl0IGRlbSBCYWt0ZXJpdW0g
Q2xvc3RyaWRpb2lkZXMgZGlmZmljaWxlIHdpcmQgZGllIERhcm1mbG9yYSBlaW5lcyBnZXN1bmRlbiBTcGVuZGVycyDDvGJlcnRy
YWdlbiDigJMgbWl0IHNlaHIgaG9oZW4gSGVpbHVuZ3NyYXRlbiB2b24gb2Z0IDgwIGJpcyA5MCBQcm96ZW50LiJ9LHsiaWQiOjEy
MywiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsZSBCYWt0ZXJpZW4gZmFuZCBlaW5lIFN0dWRpZSBkZXIgVW5pIEFyaXpvbmEgYXVm
IELDvHJvLVNjaHJlaWJ0aXNjaGVuIOKAkyB2ZXJnbGljaGVuIG1pdCBlaW5lciBLbG9icmlsbGU/IiwiYSI6WyJSdW5kIDQwMC1t
YWwgc28gdmllbGUiLCJHbGVpY2ggdmllbGUiLCJIYWxiIHNvIHZpZWxlIiwiUnVuZCA0LW1hbCBzbyB2aWVsZSJdLCJmYWN0Ijoi
S2xvYnJpbGxlbiB3ZXJkZW4gb2Z0IGdlcHV0enQsIFNjaHJlaWJ0aXNjaGUga2F1bSDigJMgb2J3b2hsIGRvcnQgZ2VnZXNzZW4s
IGdldGlwcHQgdW5kIHRlbGVmb25pZXJ0IHdpcmQuIn0seyJpZCI6MTI0LCJjYXQiOiJrbG8iLCJxIjoiV2VyIGVyZmFuZCBzY2hv
biAxNTk2IGVpbmUgVG9pbGV0dGUgbWl0IFdhc3NlcnNww7xsdW5nPyIsImEiOlsiU2lyIEpvaG4gSGFyaW5ndG9uIiwiVGhvbWFz
IENyYXBwZXIiLCJJc2FhYyBOZXd0b24iLCJUaG9tYXMgRWRpc29uIl0sImZhY3QiOiJEZXIgSMO2ZmxpbmcgYmF1dGUgZWluZSBm
w7xyIHNlaW5lIFBhdGVudGFudGUsIEvDtm5pZ2luIEVsaXNhYmV0aCBJLiBUaG9tYXMgQ3JhcHBlciBtYWNodGUgU3DDvGxrbG9z
IGVyc3QgaW0gMTkuIEphaHJodW5kZXJ0IHBvcHVsw6RyIOKAkyBlcmZ1bmRlbiBoYXQgZXIgc2llIG5pY2h0LiJ9LHsiaWQiOjEy
NSwiY2F0Ijoia2xvIiwicSI6IldvbWl0IHdpc2NodGVuIHNpY2ggZGllIFLDtm1lciBhdWYgw7ZmZmVudGxpY2hlbiBMYXRyaW5l
biB2ZXJtdXRsaWNoIGFiPyIsImEiOlsiTWl0IGVpbmVtIFNjaHdhbW0gYW0gU3RvY2siLCJNaXQgUGFweXJ1cyIsIk1pdCBTZWlk
ZW50w7xjaGVybiIsIk1pdCBBaG9ybmJsw6R0dGVybiJdLCJmYWN0IjoiRGVyIOKAnlRlcnNvcml1beKAnCBnZW5hbm50ZSBTY2h3
YW1tIHd1cmRlIHdvaGwgaW4gV2Fzc2VyIG9kZXIgRXNzaWcgYXVzZ2VzcMO8bHQgdW5kIHZvbiBhbGxlbiBiZW51dHp0LiBLbG9w
YXBpZXIgZ2FiIGVzIHp1ZXJzdCBpbiBDaGluYS4ifSx7ImlkIjoxMjYsImNhdCI6ImtsbyIsInEiOiJLYWlzZXIgVmVzcGFzaWFu
IGbDvGhydGUgaW0gYWx0ZW4gUm9tIGVpbmUgU3RldWVyIGVpbiDigJMgd29yYXVmPyIsImEiOlsiQXVmIFVyaW4iLCJBdWYgUHVw
c2UiLCJBdWYgQsOkcnRlIiwiQXVmIEZlbnN0ZXIiXSwiZmFjdCI6IkdlcmJlciB1bmQgV8Okc2NoZXIgYnJhdWNodGVuIFVyaW4g
d2VnZW4gZGVzIEFtbW9uaWFrcy4gVm9uIFZlc3Bhc2lhbiBzdGFtbXQgYW5nZWJsaWNoIGRlciBTcHJ1Y2gg4oCeUGVjdW5pYSBu
b24gb2xldOKAnCDigJMgR2VsZCBzdGlua3QgbmljaHQuIn0seyJpZCI6MTI3LCJjYXQiOiJrbG8iLCJxIjoiRHJlaHQgc2ljaCBk
YXMgV2Fzc2VyIGJlaW0gQWJmbHVzcyBhdWYgZGVyIFPDvGRoYWxia3VnZWwgYW5kZXJzaGVydW0/IiwiYSI6WyJOZWluLCBkYXMg
ZW50c2NoZWlkZXQgZGllIEJlY2tlbmZvcm0iLCJKYSwgd2VnZW4gZGVyIEVyZGRyZWh1bmciLCJKYSwgYWJlciBudXIgaW0gU29t
bWVyIiwiTnVyIGJlaSBWb2xsbW9uZCJdLCJmYWN0IjoiRGllIENvcmlvbGlza3JhZnQgaXN0IGbDvHIgV2FzY2hiZWNrZW4gdW5k
IFRvaWxldHRlbiB2aWVsIHp1IHNjaHdhY2guIERpZSBEcmVocmljaHR1bmcgaMOkbmd0IHZvbiBkZXIgRm9ybSBhYiB1bmQgZGF2
b24sIHdpZSBkYXMgV2Fzc2VyIGhpbmVpbnN0csO2bXQuIn0seyJpZCI6MTI4LCJjYXQiOiJrbG8iLCJxIjoiV2VsY2hlciBUZWls
IGRlcyBLw7ZycGVycyBoYXQga2VpbmUgQmx1dGdlZsOkw59lIHVuZCBob2x0IHNpY2ggU2F1ZXJzdG9mZiBkaXJla3QgYXVzIGRl
ciBMdWZ0PyIsImEiOlsiRGllIEhvcm5oYXV0IGRlcyBBdWdlcyIsIkRpZSBadW5nZSIsIkRpZSBMaXBwZW4iLCJEYXMgT2hybMOk
cHBjaGVuIl0sImZhY3QiOiJEYW1pdCB3aXIga2xhciBzZWhlbiwgbXVzcyBkaWUgSG9ybmhhdXQgZHVyY2hzaWNodGlnIHNlaW4g
4oCTIEJsdXRnZWbDpMOfZSB3w7xyZGVuIHN0w7ZyZW4uIFNhdWVyc3RvZmYgbmltbXQgc2llIMO8YmVyIGRlbiBUcsOkbmVuZmls
bSBhdXMgZGVyIEx1ZnQgYXVmLiJ9LHsiaWQiOjEyOSwiY2F0Ijoia2xvIiwicSI6Ildhbm4gaXN0IFdlbHR0b2lsZXR0ZW50YWc/
IiwiYSI6WyJBbSAxOS4gTm92ZW1iZXIiLCJBbSAxLiBBcHJpbCIsIkFtIDI5LiBGZWJydWFyIiwiQW0gMTEuIE5vdmVtYmVyIl0s
ImZhY3QiOiJEaWUgVmVyZWludGVuIE5hdGlvbmVuIGhhYmVuIGlobiAyMDEzIG9mZml6aWVsbCBhdXNnZXJ1ZmVuIOKAkyBkZW5u
IE1pbGxpYXJkZW4gTWVuc2NoZW4gaGFiZW4gYmlzIGhldXRlIGtlaW5lIHNpY2hlcmUgVG9pbGV0dGUuIn0seyJpZCI6MTMwLCJj
YXQiOiJrbG8iLCJxIjoiV296dSB3YXIgR8OkbnNlaGF1dCBiZWkgdW5zZXJlbiBiZWhhYXJ0ZW4gVm9yZmFocmVuIGd1dD8iLCJh
IjpbIkF1Zmdlc3RlbGx0ZXMgRmVsbCB3w6RybXQgJiB3aXJrdCBncsO2w59lciIsIlNpZSBoaWVsdCBNw7xja2VuIGZlcm4iLCJT
aWUgdmVyYmVzc2VydGUgZGFzIEdlaMO2ciIsIlNpZSBoYWxmIGJlaW0gU2Nod2l0emVuIl0sImZhY3QiOiJBdWZnZXBsdXN0ZXJ0
ZXMgRmVsbCBpc29saWVydCBiZXNzZXIgZ2VnZW4gS8OkbHRlLCB1bmQgYmVpIEdlZmFociB3aXJrdCBkYXMgVGllciBncsO2w59l
ciDigJMgd2llIGVpbmUgZmF1Y2hlbmRlIEthdHplLiBCZWkgdW5zIGlzdCBkYXZvbiBudXIgZGllIEfDpG5zZWhhdXQgw7xicmln
LiJ9LHsiaWQiOjEzMSwiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsZSBLbm9jaGVuIGhhdCBlaW4gTmV1Z2Vib3JlbmVzIGltIFZl
cmdsZWljaCB6dW0gRXJ3YWNoc2VuZW4gKDIwNik/IiwiYSI6WyJNZWhyLCBldHdhIDI3MCBiaXMgMzAwIiwiR2VuYXUgZ2xlaWNo
IHZpZWxlIiwiV2VuaWdlciwgZXR3YSAxNTAiLCJOdXIgaGFsYiBzbyB2aWVsZSJdLCJmYWN0IjoiVmllbGUgS25vY2hlbiwgenVt
IEJlaXNwaWVsIGltIFNjaMOkZGVsLCB3YWNoc2VuIGVyc3QgaW0gTGF1ZmUgZGVyIEtpbmRoZWl0IHp1c2FtbWVuLiBCZWkgRXJ3
YWNoc2VuZW4gYmxlaWJlbiBtZWlzdCAyMDYgw7xicmlnLiJ9LHsiaWQiOjEzMiwiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsZSBL
b3BmaGFhcmUgdmVybGllcnQgZWluIE1lbnNjaCBub3JtYWxlcndlaXNlIHBybyBUYWc/IiwiYSI6WyJFdHdhIDUwIGJpcyAxMDAi
LCJFdHdhIDUiLCJFdHdhIDEuMDAwIiwiRXR3YSA1LjAwMCJdLCJmYWN0IjoiQmVpIHJ1bmQgMTAwLjAwMCBIYWFyZW4gYXVmIGRl
bSBLb3BmIGbDpGxsdCBkYXMgbmljaHQgYXVmIOKAkyB1bmQgZGllIG1laXN0ZW4gd2FjaHNlbiBuYWNoLiJ9LHsiaWQiOjEzMywi
Y2F0Ijoia2xvIiwicSI6IldpZSBoZWnDn3QgZGVyIHN0ZWNoZW5kZSBLw6RsdGUtS29wZnNjaG1lcnogYmVpbSBzY2huZWxsZW4g
RWlzZXNzZW4gaW4gZGVyIEZhY2hzcHJhY2hlPyIsImEiOlsiU3BoZW5vcGFsYXRpbmUgR2FuZ2xpb25ldXJhbGdpZSIsIktyeW8t
TWlncsOkbmUiLCJHbGF6aWFsZ2llIiwiRnJpZ296ZXBoYWxpZSJdLCJmYWN0IjoiRGllIEvDpGx0ZSBhbSBHYXVtZW4gbMOkc3N0
IEJsdXRnZWbDpMOfZSBzaWNoIHNjaG5lbGwgdmVyZW5nZW4gdW5kIHdpZWRlciB3ZWl0ZW4g4oCTIGRhcyBHZWhpcm4gbWVsZGV0
IFNjaG1lcnogaGludGVyIGRlciBTdGlybi4gTGFuZ3NhbWVyIGVzc2VuIGhpbGZ0LiJ9LHsiaWQiOjEzNCwiY2F0Ijoia2xvIiwi
cSI6IldhcnVtIHdlcmRlbiBGaW5nZXIgbmFjaCBsYW5nZW0gQmFkZW4gc2NocnVtcGVsaWc/IiwiYSI6WyJOZXJ2ZW4gbGFzc2Vu
IEJsdXRnZWbDpMOfZSBzaWNoIHZlcmVuZ2VuIiwiRGllIEhhdXQgc2F1Z3Qgc2ljaCBudXIgdm9sbCBXYXNzZXIiLCJEaWUgSGF1
dCB2ZXJsaWVydCBpaHIgRmV0dCIsIkRhcyBXYXNzZXIgbMO2c3QgZGllIEhvcm5oYXV0Il0sImZhY3QiOiJTaW5kIGRpZSBGaW5n
ZXJuZXJ2ZW4gZHVyY2h0cmVubnQsIGJsZWlidCBkaWUgSGF1dCBnbGF0dCDigJMgZXMgaXN0IGFsc28gZWluZSBSZWFrdGlvbiBk
ZXMgTmVydmVuc3lzdGVtcy4gRWluZSBWZXJtdXR1bmc6IFNjaHJ1bXBlbGZpbmdlciBncmVpZmVuIGltIE5hc3NlbiBiZXNzZXIs
IHdpZSBlaW4gUmVpZmVucHJvZmlsLiJ9LHsiaWQiOjIwMSwiY2F0Ijoic2V4IiwicSI6IldpZSBoZWnDn3QgZGllIFdpc3NlbnNj
aGFmdCB2b20gS8O8c3Nlbj8iLCJhIjpbIlBoaWxlbWF0b2xvZ2llIiwiT3NjdWxvbG9naWUiLCJMYWJpb2xvZ2llIiwiQW1vcm9s
b2dpZSJdLCJmYWN0IjoiRGVyIEJlZ3JpZmYga29tbXQgdm9tIGdyaWVjaGlzY2hlbiBXb3J0IOKAnnBoaWxlbWHigJwg4oCTIGRl
ciBLdXNzLiJ9LHsiaWQiOjIwMiwiY2F0Ijoic2V4IiwicSI6IkluIHdlbGNoZSBSaWNodHVuZyBuZWlnZW4gZGllIG1laXN0ZW4g
TWVuc2NoZW4gYmVpbSBLw7xzc2VuIGRlbiBLb3BmPyIsImEiOlsiTmFjaCByZWNodHMiLCJOYWNoIGxpbmtzIiwiTmFjaCBoaW50
ZW4iLCJHbGVpY2ggb2Z0IHJlY2h0cyB3aWUgbGlua3MiXSwiZmFjdCI6IkVpbmUgaW4g4oCeTmF0dXJl4oCcIHZlcsO2ZmZlbnRs
aWNodGUgU3R1ZGllICgyMDAzKSBiZW9iYWNodGV0ZSBrw7xzc2VuZGUgUGFhcmUgaW4gZGVyIMOWZmZlbnRsaWNoa2VpdDogUnVu
ZCB6d2VpIERyaXR0ZWwgbmVpZ3RlbiBkZW4gS29wZiBuYWNoIHJlY2h0cy4ifSx7ImlkIjoyMDMsImNhdCI6InNleCIsInEiOiJX
aWUgdmllbGUgQmFrdGVyaWVuIHdlcmRlbiBiZWkgZWluZW0gMTAtU2VrdW5kZW4tWnVuZ2Vua3VzcyDDvGJlcnRyYWdlbj8iLCJh
IjpbIlJ1bmQgODAgTWlsbGlvbmVuIiwiUnVuZCA4MCIsIlJ1bmQgOC4wMDAiLCJLZWluZSBlaW56aWdlIl0sImZhY3QiOiJEYXMg
ZmFuZGVuIG5pZWRlcmzDpG5kaXNjaGUgRm9yc2NoZXIgMjAxNCBoZXJhdXMuIFBhYXJlLCBkaWUgc2ljaCBvZnQga8O8c3Nlbiwg
aGFiZW4gZWluZSDDpGhubGljaGVyZSBNdW5kZmxvcmEuIn0seyJpZCI6MjA0LCJjYXQiOiJzZXgiLCJxIjoiV29yYXVzIGJlc3Rh
bmRlbiBkaWUgw6RsdGVzdGVuIGVyaGFsdGVuZW4gS29uZG9tZSAodW0gMTY0MCwgQnVyZyBEdWRsZXkgaW4gRW5nbGFuZCk/Iiwi
YSI6WyJBdXMgVGllcmRhcm0iLCJBdXMgS2F1dHNjaHVrIiwiQXVzIExlaW5lbiIsIkF1cyBMZWRlciJdLCJmYWN0IjoiU2llIGxh
Z2VuIGluIGVpbmVyIGFsdGVuIExhdHJpbmUgZGVyIEJ1cmcuIEtvbmRvbWUgYXVzIEd1bW1pIGdpYnQgZXMgc2VpdCBkZW0gMTku
IEphaHJodW5kZXJ0LCBhdXMgTGF0ZXggc2VpdCBkZW4gMTkyMGVybi4ifSx7ImlkIjoyMDUsImNhdCI6InNleCIsInEiOiJXb2bD
vHIgd3VyZGUgZGVyIFdpcmtzdG9mZiB2b24gVmlhZ3JhIHVyc3Byw7xuZ2xpY2ggZXJmb3JzY2h0PyIsImEiOlsiR2VnZW4gSGVy
enNjaG1lcnplbiAoQW5naW5hIHBlY3RvcmlzKSIsIkdlZ2VuIEhhYXJhdXNmYWxsIiwiR2VnZW4gSGV1c2NobnVwZmVuIiwiQWxz
IFNjaGxhZm1pdHRlbCJdLCJmYWN0IjoiSW4gZGVuIFN0dWRpZW4gZmllbCBlaW5lIMO8YmVycmFzY2hlbmRlIE5lYmVud2lya3Vu
ZyBhdWYuIDE5OTgga2FtIFZpYWdyYSBkYW5uIGFscyBQb3RlbnptaXR0ZWwgYXVmIGRlbiBNYXJrdC4ifSx7ImlkIjoyMDYsImNh
dCI6InNleCIsInEiOiJXaWUgbGFuZ2UgZGF1ZXJ0IFNleCAodm9tIEVpbmRyaW5nZW4gYmlzIHp1bSBTYW1lbmVyZ3VzcykgbGF1
dCBlaW5lciBTdG9wcHVoci1TdHVkaWUgbWl0IDUwMCBQYWFyZW4gaW0gTWl0dGVsPyIsImEiOlsiRXR3YSA1IGJpcyA2IE1pbnV0
ZW4iLCJFdHdhIDEgTWludXRlIiwiRXR3YSAyMCBNaW51dGVuIiwiRXR3YSA0NSBNaW51dGVuIl0sImZhY3QiOiJEZXIgbWl0dGxl
cmUgV2VydCAoTWVkaWFuKSBsYWcgYmVpIDUsNCBNaW51dGVuIOKAkyBtaXQgcmllc2lnZW4gVW50ZXJzY2hpZWRlbjogdm9uIHVu
dGVyIGVpbmVyIE1pbnV0ZSBiaXMgw7xiZXIgNDAgTWludXRlbi4ifSx7ImlkIjoyMDcsImNhdCI6InNleCIsInEiOiJXaWUgdmll
bGUgS2Fsb3JpZW4gdmVyYnJhbm50ZW4gTcOkbm5lciBpbiBlaW5lciBrYW5hZGlzY2hlbiBTdHVkaWUgcHJvIFNleC1TZXNzaW9u
IChpbSBTY2huaXR0IHJ1bmQgMjUgTWludXRlbik/IiwiYSI6WyJSdW5kIDEwMCBrY2FsIiwiUnVuZCAxMCBrY2FsIiwiUnVuZCA1
MDAga2NhbCIsIlJ1bmQgMS4wMDAga2NhbCJdLCJmYWN0IjoiRnJhdWVuIGthbWVuIGF1ZiBydW5kIDcwIGtjYWwuIDMwIE1pbnV0
ZW4gYXVmIGRlbSBMYXVmYmFuZCB2ZXJicmFubnRlbiBpbiBkZXJzZWxiZW4gU3R1ZGllIGZhc3QgZHJlaW1hbCBzbyB2aWVsLiJ9
LHsiaWQiOjIwOCwiY2F0Ijoic2V4IiwicSI6IldpZSBsYW5nIGlzdCBlaW4gZXJpZ2llcnRlciBQZW5pcyBsYXV0IGVpbmVyIEF1
c3dlcnR1bmcgKDIwMTUpIHZvbiBNZXNzdW5nZW4gYW4gw7xiZXIgMTUuMDAwIE3DpG5uZXJuIGltIFNjaG5pdHQ/IiwiYSI6WyJF
dHdhIDEzIGNtIiwiRXR3YSA5IGNtIiwiRXR3YSAxOCBjbSIsIkV0d2EgMjIgY20iXSwiZmFjdCI6IkdlbWVzc2VuIGhhYmVuIEZh
Y2hsZXV0ZSwgbmljaHQgZGllIE3DpG5uZXIgc2VsYnN0LiBJbSBzY2hsYWZmZW4gWnVzdGFuZCB3YXJlbiBlcyBpbSBTY2huaXR0
IGd1dCA5IGNtLiJ9LHsiaWQiOjIwOSwiY2F0Ijoic2V4IiwicSI6IldlbGNoZXMgVGllciBoYXQgaW0gVmVyaMOkbHRuaXMgenVy
IEvDtnJwZXJncsO2w59lIGRlbiBsw6RuZ3N0ZW4gUGVuaXM/IiwiYSI6WyJEaWUgU2VlcG9ja2UiLCJEZXIgQmxhdXdhbCIsIkRl
ciBFbGVmYW50IiwiRGFzIFBmZXJkIl0sImZhY3QiOiJEZXIgUGVuaXMgZGVyIGZlc3RzaXR6ZW5kZW4gS3JlYnN0aWVyZSBrYW5u
IGJpcyB6dW0gQWNodGZhY2hlbiBpaHJlciBLw7ZycGVybMOkbmdlIGVycmVpY2hlbiDigJMgc28gZmluZGVuIHNpZSBQYXJ0bmVy
LCBvaG5lIHNpY2ggdm9tIEZsZWNrIHp1IGJld2VnZW4uIn0seyJpZCI6MjEwLCJjYXQiOiJzZXgiLCJxIjoiV2FzIGlzdCBlaW4g
4oCeQmFjdWx1beKAnCwgd2llIGVzIHp1bSBCZWlzcGllbCBXYWxyb3NzZSBoYWJlbj8iLCJhIjpbIkVpbiBQZW5pc2tub2NoZW4i
LCJFaW4gSG9kZW5zY2h1dHoiLCJFaW4gUGFhcnVuZ3NydWYiLCJFaW5lIEJydW5mdGthbW1lciJdLCJmYWN0IjoiVmllbGUgU8Ok
dWdldGllcmUgd2llIEh1bmRlLCBLYXR6ZW4gdW5kIGRpZSBtZWlzdGVuIEFmZmVuIGhhYmVuIGVpbmVuLiBCZWltIFdhbHJvc3Mg
d2lyZCBlciBydW5kIDYwIGNtIGxhbmcg4oCTIGRlciBNZW5zY2ggaGF0IGtlaW5lbi4ifSx7ImlkIjoyMTEsImNhdCI6InNleCIs
InEiOiJXaWUgcGFhcmVuIHNpY2ggQmV0dHdhbnplbj8iLCJhIjpbIkVyIHN0aWNodCBpaHIgaW4gZGVuIEvDtnJwZXIiLCJHYXIg
bmljaHQg4oCTIHNpZSBrbG9uZW4gc2ljaCIsIk51ciBlaW5tYWwgaW0gTGViZW4iLCJPaG5lIGplZGUgQmVyw7xocnVuZyJdLCJm
YWN0IjoiRGFzIGhlacOfdCDigJ50cmF1bWF0aXNjaGUgQmVmcnVjaHR1bmfigJw6IERhcyBNw6RubmNoZW4gZHVyY2hzdGljaHQg
ZGVuIEhpbnRlcmxlaWIgZGVzIFdlaWJjaGVucyB1bmQgc3ByaXR6dCBzZWluIFNwZXJtYSBkaXJla3QgaW4gaWhyZSBMZWliZXNo
w7ZobGUuIn0seyJpZCI6MjEyLCJjYXQiOiJzZXgiLCJxIjoiV2FzIHZlcnNjaGllw59lbiBXZWluYmVyZ3NjaG5lY2tlbiB2b3Ig
ZGVyIFBhYXJ1bmc/IiwiYSI6WyJFaW5lbiDigJ5MaWViZXNwZmVpbOKAnCBhdXMgS2FsayIsIlNjaGxlaW1iw6RsbGUiLCJEdWZ0
d29sa2VuIiwiSWhyZSBFaWVyIl0sImZhY3QiOiJEZXIgUGZlaWwgw7xiZXJ0csOkZ3QgZWluZW4gU2NobGVpbSwgZGVyIG1laHIg
U3Blcm1pZW4gw7xiZXJsZWJlbiBsw6Rzc3QuIFNjaG5lY2tlbiBzaW5kIFp3aXR0ZXIg4oCTIGJlaWRlIHNpbmQgTcOkbm5jaGVu
IHVuZCBXZWliY2hlbiB6dWdsZWljaC4ifSx7ImlkIjoyMTMsImNhdCI6InNleCIsInEiOiJXYXMgcGFzc2llcnQgaW4gZWluZXIg
Q2xvd25maXNjaC1HcnVwcGUsIHdlbm4gZGFzIFdlaWJjaGVuIHN0aXJidD8iLCJhIjpbIkRhcyBncsO2w590ZSBNw6RubmNoZW4g
d2lyZCBXZWliY2hlbiIsIkRpZSBHcnVwcGUgbMO2c3Qgc2ljaCBhdWYiLCJFaW4gV2VpYmNoZW4ga29tbXQgdm9uIGF1w59lbiIs
IkFsbGUgTcOkbm5jaGVuIHN0ZXJiZW4iXSwiZmFjdCI6IkNsb3duZmlzY2hlIHNpbmQgenVlcnN0IGFsbGUgbcOkbm5saWNoLiBJ
bSBlY2h0ZW4gTGViZW4gd8OkcmUgTmVtb3MgVmF0ZXIgbmFjaCBkZW0gVG9kIGRlciBNdXR0ZXIgYWxzbyB6dW0gV2VpYmNoZW4g
Z2V3b3JkZW4g4oCmIn0seyJpZCI6MjE0LCJjYXQiOiJzZXgiLCJxIjoiQmVpIHdlbGNoZW4gVGllcmVuIHdlcmRlbiBkaWUgTcOk
bm5jaGVuIHNjaHdhbmdlcj8iLCJhIjpbIlNlZXBmZXJkY2hlbiIsIlBpbmd1aW5lIiwiRGVsZmluZSIsIkvDpG5ndXJ1cyJdLCJm
YWN0IjoiRGFzIFdlaWJjaGVuIGxlZ3QgZGllIEVpZXIgaW4gZWluZSBCcnV0dGFzY2hlIGFtIEJhdWNoIGRlcyBNw6RubmNoZW5z
LiBFciB0csOkZ3Qgc2llIGF1cyB1bmQgYnJpbmd0IGRpZSBKdW5nZW4genVyIFdlbHQuIn0seyJpZCI6MjE1LCJjYXQiOiJzZXgi
LCJxIjoiV2llIHdpcmJ0IGRhcyBNw6RubmNoZW4gZGVyIFBmYXVlbnNwaW5uZSB1bSBlaW4gV2VpYmNoZW4/IiwiYSI6WyJNaXQg
ZWluZW0gYnVudGVuIFRhbnoiLCJNaXQgZWluZW0gTmV0eiBhbHMgR2VzY2hlbmsiLCJNaXQgbGF1dGVtIFppcnBlbiIsIk1pdCBM
ZXVjaHRzaWduYWxlbiJdLCJmYWN0IjoiRXIgc3RlbGx0IHNlaW5lbiBmYXJiaWdlbiBIaW50ZXJsZWliIGF1ZiB1bmQgd2VkZWx0
IG1pdCBkZW4gQmVpbmVuLiBHZWbDpGxsdCBkZXIgVGFueiBuaWNodCwga2FubiBkYXMgV2VpYmNoZW4gaWhuIGF1ZmZyZXNzZW4u
In0seyJpZCI6MjE2LCJjYXQiOiJzZXgiLCJxIjoiV29taXQgdmVyc3VjaHRlbiBjaGluZXNpc2NoZSBab29zLCBQYW5kYXMgaW4g
UGFhcnVuZ3NsYXVuZSB6dSBicmluZ2VuPyIsImEiOlsiTWl0IFZpZGVvcyB2b24gUGFuZGEtU2V4IiwiTWl0IER1ZnRrZXJ6ZW4i
LCJNaXQgQmFtYnVzLVNjaG5hcHMiLCJNaXQgU2NoYXVtYsOkZGVybiJdLCJmYWN0IjoiRGFzIOKAnlBhbmRhLVBvcm5v4oCcLVBy
b2dyYW1tIHNvbGx0ZSB6ZWlnZW4sIHdpZSBlcyBnZWh0LiBIZXV0ZSBrbGFwcHQgZGllIFp1Y2h0IGluIEdlZmFuZ2Vuc2NoYWZ0
IGRldXRsaWNoIGJlc3Nlci4ifSx7ImlkIjoyMTcsImNhdCI6InNleCIsInEiOiJXYXMgYmVzY2hyZWlidCBkZXIg4oCeQ29vbGlk
Z2UtRWZmZWt04oCcPyIsImEiOlsiTWVociBMdXN0IGR1cmNoIG5ldWUgUGFydG5lciIsIldlbmlnZXIgTHVzdCBiZWkgSGl0emUi
LCJNZWhyIEx1c3QgaW0gRnLDvGhsaW5nIiwiTWVociBUcmV1ZSBkdXJjaCBLdXNjaGVsbiJdLCJmYWN0IjoiQmVuYW5udCBuYWNo
IFVTLVByw6RzaWRlbnQgQ2FsdmluIENvb2xpZGdlIHdlZ2VuIGVpbmVyIEFuZWtkb3RlIMO8YmVyIEjDpGhuZSDigJMgZGllIGFi
ZXIgd29obCBlcmZ1bmRlbiBpc3QuIERlciBFZmZla3Qgc2VsYnN0IGlzdCBiZWkgdmllbGVuIFRpZXJhcnRlbiBiZWxlZ3QuIn0s
eyJpZCI6MjE4LCJjYXQiOiJzZXgiLCJxIjoiTmFjaCB3ZW0gaXN0IGRlciDigJ5HLVB1bmt04oCcIGJlbmFubnQ/IiwiYSI6WyJO
YWNoIGRlbSBBcnp0IEVybnN0IEdyw6RmZW5iZXJnIiwiTmFjaCBkZW0gV29ydCDigJ5nZWhlaW3igJwiLCJOYWNoIGRlciBHw7Z0
dGluIEdhaWEiLCJOYWNoIGRlbSBCdWNoc3RhYmVuIGbDvHIg4oCeR2zDvGNr4oCcIl0sImZhY3QiOiJEZXIgZGV1dHNjaGUgR3lu
w6Rrb2xvZ2UgYmVzY2hyaWViIGRpZSBab25lIDE5NTAsIGRlbiBOYW1lbiBiZWthbSBzaWUgZXJzdCAxOTgxLiBPYiBlcyBkZW4g
Ry1QdW5rdCBhbHMgZWlnZW5lIFN0cnVrdHVyIGdpYnQsIGlzdCBiaXMgaGV1dGUgdW1zdHJpdHRlbi4ifSx7ImlkIjoyMTksImNh
dCI6InNleCIsInEiOiJXYXMgYmVkZXV0ZXQgZGVyIG1lZGl6aW5pc2NoZSBCZWdyaWZmIOKAnlByaWFwaXNtdXPigJw/IiwiYSI6
WyJEYXVlcmVyZWt0aW9uIG9obmUgTHVzdCIsIkFuZ3N0IHZvciBTZXgiLCJTZXggaW0gRnJlaWVuIiwiw5xiZXJtw6TDn2lnZXMg
S8O8c3NlbiJdLCJmYWN0IjoiQmVuYW5udCBuYWNoIGRlbSBncmllY2hpc2NoZW4gRnJ1Y2h0YmFya2VpdHNnb3R0IFByaWFwb3Mu
IEjDpGx0IGVpbmUgRXJla3Rpb24gbMOkbmdlciBhbHMgdmllciBTdHVuZGVuIGFuLCBpc3QgZGFzIGVpbiBOb3RmYWxsLiJ9LHsi
aWQiOjIyMCwiY2F0Ijoic2V4IiwicSI6IldhcnVtIGxpZWdlbiBkaWUgSG9kZW4gYXXDn2VyaGFsYiBkZXMgS8O2cnBlcnM/Iiwi
YSI6WyJTcGVybWllbiBicmF1Y2hlbiBlcyBrw7xobGVyIiwiRGFtaXQgc2llIG1laHIgUGxhdHogaGFiZW4iLCJadW0gU2NodXR6
IHZvciBTdMO2w59lbiIsIkRhcyBoYXQgZ2FyIGtlaW5lbiBHcnVuZCJdLCJmYWN0IjoiU3Blcm1pZW4gZW50c3RlaGVuIGFtIGJl
c3RlbiBlaW4gcGFhciBHcmFkIHVudGVyIEvDtnJwZXJ0ZW1wZXJhdHVyLiBCZWkgS8OkbHRlIHppZWh0IGVpbiBNdXNrZWwgZGll
IEhvZGVuIG7DpGhlciBhbiBkZW4gS8O2cnBlci4ifSx7ImlkIjoyMjEsImNhdCI6InNleCIsInEiOiJXZWxjaGVyIEhvZGVuIGjD
pG5ndCBiZWkgZGVuIG1laXN0ZW4gTcOkbm5lcm4gdGllZmVyPyIsImEiOlsiRGVyIGxpbmtlIiwiRGVyIHJlY2h0ZSIsIkJlaWRl
IGltbWVyIGdsZWljaCIsIkRhcyB3ZWNoc2VsdCB0w6RnbGljaCJdLCJmYWN0IjoiRGVyIHJlY2h0ZSBzaXR6dCBtZWlzdCBldHdh
cyBow7ZoZXIgdW5kIGlzdCBkYWbDvHIgb2Z0IGV0d2FzIGdyw7bDn2VyLiBTY2hvbiB2aWVsZSBhbnRpa2UgU3RhdHVlbiB6ZWln
ZW4gZGVuIGxpbmtlbiB0aWVmZXIuIn0seyJpZCI6MjIyLCJjYXQiOiJzZXgiLCJxIjoiRGFzIGF6dGVraXNjaGUgV29ydCBmw7xy
IEF2b2NhZG8gKOKAnsSBaHVhY2F0bOKAnCkgd3VyZGUgYXVjaCBiZW51dHp0IGbDvHIg4oCmIiwiYSI6WyLigKYgSG9kZW4iLCLi
gKYgQnLDvHN0ZSIsIuKApiBIZXJ6Iiwi4oCmIEJhdWNobmFiZWwiXSwiZmFjdCI6IldvaGwgd2VnZW4gZGVyIEZvcm0uIMOcYmVy
IGRhcyBzcGFuaXNjaGUg4oCeYWd1YWNhdGXigJwgd3VyZGUgZGFyYXVzIHVuc2VyIFdvcnQg4oCeQXZvY2Fkb+KAnC4ifSx7Imlk
IjoyMjMsImNhdCI6InNleCIsInEiOiJXb2hlciBoYXQgZGllIE9yY2hpZGVlIGlocmVuIE5hbWVuPyIsImEiOlsiVm9tIGdyaWVj
aGlzY2hlbiBXb3J0IGbDvHIgSG9kZW4iLCJWb20gbGF0ZWluaXNjaGVuIFdvcnQgZsO8ciBLdXNzIiwiVm9tIGdyaWVjaGlzY2hl
biBXb3J0IGbDvHIgR29sZCIsIlZvbSBncmllY2hpc2NoZW4gV29ydCBmw7xyIER1ZnQiXSwiZmFjdCI6IkRpZSBLbm9sbGVuIG1h
bmNoZXIgT3JjaGlkZWVuIGVyaW5uZXJuIGFuIGVpbiBQYWFyIEhvZGVuIOKAkyBncmllY2hpc2NoIOKAnm9yY2hpc+KAnC4gRGFo
ZXIga29tbXQgYXVjaCBkZXIgQXJ6dGJlZ3JpZmYg4oCeT3JjaGl0aXPigJwgZsO8ciBIb2RlbmVudHrDvG5kdW5nLiJ9LHsiaWQi
OjIyNCwiY2F0Ijoic2V4IiwicSI6IldvaGVyIGtvbW10IGRhcyBXb3J0IOKAnlZhbmlsbGXigJw/IiwiYSI6WyJWb24gbGF0ZWlu
aXNjaCDigJ52YWdpbmHigJwgKFNjaGVpZGUpIiwiVm9uIOKAnnZhbnVz4oCcIChlaXRlbCkiLCJWb20gTmFtZW4gZWluZXMgU2Vl
ZmFocmVycyIsIlZvbSBhenRla2lzY2hlbiBXb3J0IGbDvHIgU2Nob3RlIl0sImZhY3QiOiJTcGFuaXNjaCDigJ52YWluaWxsYeKA
nCBoZWnDn3Qga2xlaW5lIEjDvGxzZSDigJMgd2VnZW4gZGVyIEZvcm0gZGVyIFNjaG90ZW4uIERhcyBsYXRlaW5pc2NoZSDigJ52
YWdpbmHigJwgYmVkZXV0ZXRlIHVyc3Byw7xuZ2xpY2ggU2Nod2VydHNjaGVpZGUuIn0seyJpZCI6MjI1LCJjYXQiOiJzZXgiLCJx
IjoiTWFjaGVuIEF1c3Rlcm4gbmFjaHdlaXNsaWNoIEx1c3QgYXVmIFNleD8iLCJhIjpbIk5laW4sIGRhcyBpc3QgbmljaHQgYmVs
ZWd0IiwiSmEsIGR1cmNoIGVpbmVuIExvY2tzdG9mZiIsIkphLCBhYmVyIG51ciByb2giLCJKYSwgYWJlciBudXIgYmVpIE3DpG5u
ZXJuIl0sImZhY3QiOiJBdXN0ZXJuIGVudGhhbHRlbiB2aWVsIFppbmssIGRhcyBmw7xyIGRpZSBTcGVybWllbmJpbGR1bmcgd2lj
aHRpZyBpc3QuIEVpbmUgbHVzdGbDtnJkZXJuZGUgV2lya3VuZyBpc3QgYWJlciBuaWNodCBuYWNoZ2V3aWVzZW4uIn0seyJpZCI6
MjI2LCJjYXQiOiJzZXgiLCJxIjoiV2llIHZpZWxlIEVyZWt0aW9uZW4gaGF0IGVpbiBnZXN1bmRlciBNYW5uIHVuZ2Vmw6RociBw
cm8gTmFjaHQgaW0gU2NobGFmPyIsImEiOlsiMyBiaXMgNSIsIktlaW5lIiwiR2VuYXUgMSIsIsOcYmVyIDIwIl0sImZhY3QiOiJT
aWUga29tbWVuIHZvciBhbGxlbSBpbSBSRU0tU2NobGFmLCBoYWJlbiBtZWlzdCBuaWNodHMgbWl0IFNleC1UcsOkdW1lbiB6dSB0
dW4gdW5kIHNpbmQgZWluIFplaWNoZW4gZsO8ciBnZXN1bmRlIEdlZsOkw59lIHVuZCBOZXJ2ZW4uIn0seyJpZCI6MjI3LCJjYXQi
OiJzZXgiLCJxIjoiV2FydW0gaGFiZW4gTcOkbm5lciBCcnVzdHdhcnplbj8iLCJhIjpbIlNpZSBlbnRzdGVoZW4gdm9yIGRlciBH
ZXNjaGxlY2h0c2VudHdpY2tsdW5nIiwiRnLDvGhlciBzdGlsbHRlbiBhdWNoIE3DpG5uZXIiLCJadXIgV8Okcm1lcmVndWxpZXJ1
bmciLCJBbHMgw5xiZXJibGVpYnNlbCBkZXIgRmlzY2hlIl0sImZhY3QiOiJBbGxlIEVtYnJ5b25lbiBmb2xnZW4gYW5mYW5ncyBk
ZW1zZWxiZW4gQmF1cGxhbi4gQnJ1c3R3YXJ6ZW4gd2VyZGVuIGFuZ2VsZWd0LCBiZXZvciBzaWNoIGVudHNjaGVpZGV0LCBvYiBl
aW4gSnVuZ2Ugb2RlciBlaW4gTcOkZGNoZW4gZW50c3RlaHQuIn0seyJpZCI6MjI4LCJjYXQiOiJzZXgiLCJxIjoiV2FubiBrYW0g
ZGllIEFudGliYWJ5cGlsbGUgaW4gV2VzdGRldXRzY2hsYW5kIGF1ZiBkZW4gTWFya3Q/IiwiYSI6WyIxOTYxIiwiMTkzMSIsIjE5
NTEiLCIxOTgxIl0sImZhY3QiOiJPZmZpemllbGwgd3VyZGUgc2llIGFscyBNaXR0ZWwgZ2VnZW4gTWVuc3RydWF0aW9uc2Jlc2No
d2VyZGVuIHZlcmthdWZ0IHVuZCBtZWlzdCBudXIgdmVyaGVpcmF0ZXRlbiBGcmF1ZW4gdmVyc2NocmllYmVuLiBJbiBkZXIgRERS
IGZvbGd0ZSAxOTY1IGRpZSDigJ5XdW5zY2hraW5kcGlsbGXigJwuIn0seyJpZCI6MjI5LCJjYXQiOiJzZXgiLCJxIjoiV2llIHZp
ZWxlIE5lcnZlbmZhc2VybiB2ZXJzb3JnZW4gZGllIEtsaXRvcmlzIGxhdXQgZWluZXIgWsOkaGx1bmcgdm9uIDIwMjI/IiwiYSI6
WyLDnGJlciAxMC4wMDAiLCJSdW5kIDEwMCIsIlJ1bmQgMS4wMDAiLCLDnGJlciAxIE1pbGxpb24iXSwiZmFjdCI6IkZvcnNjaGVy
IGluIE9yZWdvbiB6w6RobHRlbiBpbSBTY2huaXR0IGd1dCAxMC4wMDAuIERpZSBsYW5nZSB6aXRpZXJ0ZSBaYWhsIDguMDAwIHN0
YW1tdGUgdXJzcHLDvG5nbGljaCBhdXMgZWluZXIgU3R1ZGllIGFuIEvDvGhlbi4ifSx7ImlkIjoyMzAsImNhdCI6InNleCIsInEi
OiJXb3J1bSBnZWh0IGVzIGltIGluZGlzY2hlbiDigJ5LYW1hc3V0cmHigJwgenVtIGdyw7bDn3RlbiBUZWlsPyIsImEiOlsiVW0g
TGllYmUsIFBhcnRuZXJzY2hhZnQgJiBMZWJlbnNrdW5zdCIsIlVtIFNleHN0ZWxsdW5nZW4iLCJVbSBZb2dhIiwiVW0gS29jaHJl
emVwdGUiXSwiZmFjdCI6Ik51ciBlaW4gVGVpbCBkZXMgw7xiZXIgMS41MDAgSmFocmUgYWx0ZW4gV2Vya3MgYmVzY2hyZWlidCBT
dGVsbHVuZ2VuLiBFcyBnZWh0IGF1Y2ggdW0gUGFydG5lcnN1Y2hlLCBFaGUgdW5kIGVpbiBnZW51c3N2b2xsZXMgTGViZW4uIn0s
eyJpZCI6MjMxLCJjYXQiOiJzZXgiLCJxIjoiV2FzIG1hY2h0IGRhcyBHb3R0ZXNhbmJldGVyaW4tV2VpYmNoZW4gbWFuY2htYWwg
YmVpIGRlciBQYWFydW5nPyIsImEiOlsiRXMgZnJpc3N0IGRlbSBNw6RubmNoZW4gZGVuIEtvcGYgYWIiLCJFcyB2ZXJzdGVja3Qg
ZGFzIE3DpG5uY2hlbiIsIkVzIGbDvHR0ZXJ0IGRhcyBNw6RubmNoZW4iLCJFcyBzaW5ndCBmw7xyIGRhcyBNw6RubmNoZW4iXSwi
ZmFjdCI6IkluIGRlciBOYXR1ciBwYXNzaWVydCBkYXMgc2VsdGVuZXIgYWxzIGltIExhYm9yLiBEYXMgTcOkbm5jaGVuIGthbm4g
c2ljaCDDvGJyaWdlbnMgYXVjaCBvaG5lIEtvcGYgbm9jaCB3ZWl0ZXIgcGFhcmVuLiJ9LHsiaWQiOjIzMiwiY2F0Ijoic2V4Iiwi
cSI6IldpZSBsYW5nIGthbm4gZGVyIFBlbmlzIGVpbmVzIEJsYXV3YWxzIHdlcmRlbj8iLCJhIjpbIjIgYmlzIDMgTWV0ZXIiLCJS
dW5kIDUwIGNtIiwiUnVuZCAxIE1ldGVyIiwiUnVuZCAxMCBNZXRlciJdLCJmYWN0IjoiRGFzIGlzdCBkZXIgZ3LDtsOfdGUgUGVu
aXMgaW0gZ2FuemVuIFRpZXJyZWljaCDigJMgaW0gVmVyaMOkbHRuaXMgenVtIGJpcyB6dSAzMCBNZXRlciBsYW5nZW4gV2FsIGFi
ZXIgZWhlciBiZXNjaGVpZGVuLiJ9LHsiaWQiOjIzMywiY2F0Ijoic2V4IiwicSI6IldlbGNoZXMgVGllciBoYXQgZWluZW4gUGVu
aXMgbWl0IHZpZXIgS8O2cGZlbj8iLCJhIjpbIkRlciBBbWVpc2VuaWdlbCIsIkRlciBPa3RvcHVzIiwiRGVyIERlbGZpbiIsIkRl
ciBIaXJzY2giXSwiZmFjdCI6IkJlaW0gQW1laXNlbmlnZWwgKEVjaGlkbmEpIHdlcmRlbiBiZWkgZGVyIFBhYXJ1bmcgaW1tZXIg
bnVyIHp3ZWkgZGVyIHZpZXIgS8O2cGZlIGdlbnV0enQg4oCTIHVuZCB6d2FyIGFid2VjaHNlbG5kLiJ9LHsiaWQiOjIzNCwiY2F0
Ijoic2V4IiwicSI6IldhcyBwYXNzaWVydCBtaXQgRHJvaG5lbiAobcOkbm5saWNoZW4gQmllbmVuKSBuYWNoIGRlciBQYWFydW5n
IG1pdCBkZXIgS8O2bmlnaW4/IiwiYSI6WyJTaWUgc3RlcmJlbiIsIlNpZSB3ZXJkZW4gQXJiZWl0ZXIiLCJTaWUgZ3LDvG5kZW4g
ZWluIG5ldWVzIFZvbGsiLCJTaWUgd2VyZGVuIEvDtm5pZyJdLCJmYWN0IjoiQmVpIGRlciBQYWFydW5nIHJlacOfdCBpaHIgR2Vz
Y2hsZWNodHN0ZWlsIGFiIHVuZCBibGVpYnQgaW4gZGVyIEvDtm5pZ2luIHN0ZWNrZW4uIERyb2huZW4sIGRpZSBuaWNodCB6dW0g
WnVnIGtvbW1lbiwgd2VyZGVuIGltIFNww6R0c29tbWVyIGF1cyBkZW0gU3RvY2sgZ2V3b3JmZW4uIn0seyJpZCI6MjM1LCJjYXQi
OiJzZXgiLCJxIjoiV2llIG9mdCBwYWFyZW4gc2ljaCBMw7Z3ZW4gaW4gZGVyIFBhYXJ1bmdzemVpdCBhbSBUYWc/IiwiYSI6WyJE
dXR6ZW5kZSBNYWxlIiwiSMO2Y2hzdGVucyBlaW5tYWwiLCJFdHdhIGRyZWltYWwiLCJHZW5hdSBzaWViZW5tYWwiXSwiZmFjdCI6
IkVpbiBwYWFyIFRhZ2UgbGFuZyBwYWFydCBzaWNoIGVpbiBMw7Z3ZW5wYWFyIGV0d2EgYWxsZSAxNSBiaXMgMzAgTWludXRlbiDi
gJMgamVkZXMgTWFsIGFiZXIgbnVyIGbDvHIgcnVuZCAyMCBTZWt1bmRlbi4ifSx7ImlkIjoyMzYsImNhdCI6InNleCIsInEiOiJX
aWUgbmVubnQgbWFuIGRpZSBBbmdzdCB2b3IgU2V4PyIsImEiOlsiR2Vub3Bob2JpZSIsIk5vbW9waG9iaWUiLCJLb3VtcG91bm9w
aG9iaWUiLCJFcmdvcGhvYmllIl0sImZhY3QiOiJOb21vcGhvYmllIGlzdCBkaWUgQW5nc3QsIG9obmUgSGFuZHkgenUgc2Vpbiwg
S291bXBvdW5vcGhvYmllIGRpZSBBbmdzdCB2b3IgS27DtnBmZW4g4oCTIHVuZCBFcmdvcGhvYmllIGRpZSBBbmdzdCB2b3IgZGVy
IEFyYmVpdC4ifSx7ImlkIjoyMzcsImNhdCI6InNleCIsInEiOiJXZWxjaGUgTWVuc2NoZW5hZmZlbiBzaW5kIGRhZsO8ciBiZWth
bm50LCBTdHJlaXQgb2Z0IG1pdCBTZXggenUgc2NobGljaHRlbj8iLCJhIjpbIkJvbm9ib3MiLCJHb3JpbGxhcyIsIk9yYW5nLVV0
YW5zIiwiR2liYm9ucyJdLCJmYWN0IjoiQm9ub2JvcyBzaW5kIOKAkyB6dXNhbW1lbiBtaXQgU2NoaW1wYW5zZW4g4oCTIHVuc2Vy
ZSBlbmdzdGVuIFZlcndhbmR0ZW4uIEJlaSBpaG5lbiBlbnRzY2jDpHJmZW4gc2V4dWVsbGUgS29udGFrdGUgb2Z0IFNwYW5udW5n
ZW4gaW4gZGVyIEdydXBwZS4ifSx7ImlkIjoyMzgsImNhdCI6InNleCIsInEiOiJXaWUgbGFuZ2Uga8O2bm5lbiBTcGVybWllbiBp
bSBLw7ZycGVyIGRlciBGcmF1IMO8YmVybGViZW4/IiwiYSI6WyJCaXMgenUgNSBUYWdlIiwiRXR3YSAxMCBNaW51dGVuIiwiRXR3
YSAxIFN0dW5kZSIsIkV0d2EgMSBNb25hdCJdLCJmYWN0IjoiRGFydW0ga2FubiBhdWNoIFNleCBlaW4gcGFhciBUYWdlIHZvciBk
ZW0gRWlzcHJ1bmcgbm9jaCB6dSBlaW5lciBTY2h3YW5nZXJzY2hhZnQgZsO8aHJlbi4ifSx7ImlkIjozMDEsImNhdCI6InRpZXJl
IiwicSI6IldpZSBvZnQgZ2VodCBlaW4gRHJlaWZpbmdlcmZhdWx0aWVyIHVuZ2Vmw6RociBhdWZzIEtsbz8iLCJhIjpbIkV0d2Eg
ZWlubWFsIHBybyBXb2NoZSIsIlplaG5tYWwgYW0gVGFnIiwiRWlubWFsIGltIE1vbmF0IiwiRWlubWFsIGltIEphaHIiXSwiZmFj
dCI6IkRhZsO8ciBrbGV0dGVydCBlcyBtZWlzdCBleHRyYSB2b20gQmF1bSBoZXJ1bnRlciDigJMgZWluIGdlZsOkaHJsaWNoZXIg
QXVzZmx1ZywgZGVubiBhbSBCb2RlbiBpc3QgZXMgUmF1YnRpZXJlbiBmYXN0IHNjaHV0emxvcyBhdXNnZWxpZWZlcnQuIn0seyJp
ZCI6MzAyLCJjYXQiOiJ0aWVyZSIsInEiOiJXZWxjaGUgRm9ybSBoYXQgZGVyIEtvdCB2b24gV29tYmF0cz8iLCJhIjpbIlfDvHJm
ZWxmw7ZybWlnIiwiS3VnZWxydW5kIiwiU3Rlcm5mw7ZybWlnIiwiU3BpcmFsaWciXSwiZmFjdCI6IlVudGVyc2NoaWVkbGljaCBk
ZWhuYmFyZSBBYnNjaG5pdHRlIGltIERhcm0gZm9ybWVuIGRpZSBXw7xyZmVsLiBEaWUgRm9yc2NodW5nIGRhenUgYmVrYW0gMjAx
OSBkZW4gSWctTm9iZWxwcmVpcyDigJMgZWluZW4gUHJlaXMgZsO8ciBXaXNzZW5zY2hhZnQsIGRpZSBlcnN0IHp1bSBMYWNoZW4g
dW5kIGRhbm4genVtIE5hY2hkZW5rZW4gYnJpbmd0LiJ9LHsiaWQiOjMwMywiY2F0IjoidGllcmUiLCJxIjoiV2llIHZlcnN0w6Ru
ZGlnZW4gc2ljaCBIZXJpbmdlIHZlcm11dGxpY2g/IiwiYSI6WyJNaXQgUHVwc2dlcsOkdXNjaGVuIiwiTWl0IEZhcmJ3ZWNoc2Vs
biIsIk1pdCBGbG9zc2Vuc2NobMOkZ2VuIiwiTWl0IFN0cm9tc3TDtsOfZW4iXSwiZmFjdCI6IlNpZSBsYXNzZW4gTHVmdCBhdXMg
ZGVtIEhpbnRlcnRlaWwgZW50d2VpY2hlbiB1bmQgZXJ6ZXVnZW4gc28gS25hdHRlcmdlcsOkdXNjaGUuIEZvcnNjaGVyIG5hbm50
ZW4gc2llIOKAnkZhc3QgUmVwZXRpdGl2ZSBUaWNrc+KAnCDigJMga3VyeiBGUlQuIERhZsO8ciBnYWIgZXMgMjAwNCBkZW4gSWct
Tm9iZWxwcmVpcy4ifSx7ImlkIjozMDQsImNhdCI6InRpZXJlIiwicSI6IldhcnVtIHNpbmQgRmxhbWluZ29zIHJvc2E/IiwiYSI6
WyJEdXJjaCBGYXJic3RvZmZlIGltIEZ1dHRlciIsIkR1cmNoIFNvbm5lbmJyYW5kIiwiU2llIHNjaGzDvHBmZW4gc2Nob24gcm9z
YSIsIkR1cmNoIGRhcyBTYWx6d2Fzc2VyIl0sImZhY3QiOiJLbGVpbmUgS3JlYnNlIHVuZCBBbGdlbiBlbnRoYWx0ZW4gQ2Fyb3Rp
bm9pZGUsIGRpZSBzaWNoIGluIGRlbiBGZWRlcm4gZWlubGFnZXJuLiBGbGFtaW5nby1Lw7xrZW4gc2luZCB6dWVyc3QgZ3JhdS13
ZWnDny4ifSx7ImlkIjozMDUsImNhdCI6InRpZXJlIiwicSI6IldpZSB2aWVsZSBIZXJ6ZW4gaGF0IGVpbiBPa3RvcHVzPyIsImEi
OlsiRHJlaSIsIkVpbnMiLCJad2VpIiwiQWNodCJdLCJmYWN0IjoiWndlaSBwdW1wZW4gQmx1dCBkdXJjaCBkaWUgS2llbWVuLCBl
aW5zIGR1cmNoIGRlbiBLw7ZycGVyLiBVbmQgZGFzIEJsdXQgaXN0IGJsYXUg4oCTIHdlZ2VuIGRlcyBrdXBmZXJoYWx0aWdlbiBC
bHV0ZmFyYnN0b2ZmcyBIw6Rtb2N5YW5pbi4ifSx7ImlkIjozMDYsImNhdCI6InRpZXJlIiwicSI6IldhcyBrYW5uIGVpbiBhdXNn
ZXdhY2hzZW5lciBFbGVmYW50IG5pY2h0PyIsImEiOlsiU3ByaW5nZW4iLCJTY2h3aW1tZW4iLCJSw7xja3fDpHJ0c2dlaGVuIiwi
SW0gU3RlaGVuIHNjaGxhZmVuIl0sImZhY3QiOiJTZWxic3QgYmVpIEjDtmNoc3RnZXNjaHdpbmRpZ2tlaXQgaGF0IGVpbiBFbGVm
YW50IGltbWVyIG1pbmRlc3RlbnMgZWluZW4gRnXDnyBhbSBCb2Rlbi4gU2Nod2ltbWVuIGthbm4gZXIgZGFnZWdlbiBzZWhyIGd1
dC4ifSx7ImlkIjozMDcsImNhdCI6InRpZXJlIiwicSI6IldpZSB2aWVsZSBIYWxzd2lyYmVsIGhhdCBlaW5lIEdpcmFmZmU/Iiwi
YSI6WyJTaWViZW4sIHdpZSBkZXIgTWVuc2NoIiwiRXR3YSAyMCIsIkV0d2EgNTAiLCJad8O2bGYiXSwiZmFjdCI6IkZhc3QgYWxs
ZSBTw6R1Z2V0aWVyZSBoYWJlbiBzaWViZW4gSGFsc3dpcmJlbC4gQmVpIGRlciBHaXJhZmZlIGlzdCBqZWRlciBlaW56ZWxuZSBh
YmVyIGJpcyB6dSBydW5kIDI1IGNtIGxhbmcuIn0seyJpZCI6MzA4LCJjYXQiOiJ0aWVyZSIsInEiOiJXYXJ1bSBpc3QgZGllIFp1
bmdlIGRlciBHaXJhZmZlIHNvIGR1bmtlbCAoYmxhdXNjaHdhcnopPyIsImEiOlsiVmVybXV0bGljaCBhbHMgU29ubmVuc2NodXR6
IiwiVm9tIFNhZnQgZGVyIEFrYXppZW4iLCJXZWdlbiBTYXVlcnN0b2ZmbWFuZ2VsIiwiWnVyIEFic2NocmVja3VuZyB2b24gRmVp
bmRlbiJdLCJmYWN0IjoiRGllIHJ1bmQgNDUgY20gbGFuZ2UgWnVuZ2UgaXN0IGJlaW0gRnJlc3NlbiBvZnQgbGFuZ2UgaW4gZGVy
IFNvbm5lLiBEaWUgZHVua2xlIEZhcmJlIHNvbGwgc2llIHZvciBTb25uZW5icmFuZCBzY2jDvHR6ZW4g4oCTIGdhbnogc2ljaGVy
IGJlbGVndCBpc3QgZGFzIGFiZXIgbmljaHQuIn0seyJpZCI6MzA5LCJjYXQiOiJ0aWVyZSIsInEiOiJXZWxjaGUgVGllcmUgaGFi
ZW4gRmluZ2VyYWJkcsO8Y2tlLCBkaWUgdW5zZXJlbiB6dW0gVmVyd2VjaHNlbG4gw6RobmxpY2ggc2luZD8iLCJhIjpbIktvYWxh
cyIsIkh1bmRlIiwiS2F0emVuIiwiS8Okbmd1cnVzIl0sImZhY3QiOiJTZWxic3QgdW50ZXIgZGVtIE1pa3Jvc2tvcCBzaW5kIHNp
ZSBrYXVtIHZvbiBtZW5zY2hsaWNoZW4genUgdW50ZXJzY2hlaWRlbiDigJMgZGFiZWkgc2luZCBLb2FsYXMgZ2FyIG5pY2h0IGVu
ZyBtaXQgdW5zIHZlcndhbmR0LiJ9LHsiaWQiOjMxMCwiY2F0IjoidGllcmUiLCJxIjoiV2llIHNjaGxhZmVuIERlbGZpbmUsIG9o
bmUgenUgZXJ0cmlua2VuPyIsImEiOlsiTWl0IG51ciBlaW5lciBHZWhpcm5ow6RsZnRlIiwiR2FyIG5pY2h0IiwiQXVmIGRlbSBN
ZWVyZXNncnVuZCIsIk1pdCBMdWZ0Ymxhc2VuIHVudGVyIGRlciBGbG9zc2UiXSwiZmFjdCI6IkVpbmUgSGlybmjDpGxmdGUgcnVo
dCwgZGllIGFuZGVyZSBrw7xtbWVydCBzaWNoIHVtcyBBdG1lbiB1bmQgcGFzc3QgYXVmLiBEYWJlaSBibGVpYnQgb2Z0IGVpbiBB
dWdlIG9mZmVuLiJ9LHsiaWQiOjMxMSwiY2F0IjoidGllcmUiLCJxIjoiV2VsY2hlIFbDtmdlbCBrw7ZubmVuIHLDvGNrd8OkcnRz
IGZsaWVnZW4/IiwiYSI6WyJLb2xpYnJpcyIsIkFkbGVyIiwiU3BhdHplbiIsIlN0w7ZyY2hlIl0sImZhY3QiOiJLb2xpYnJpcyBz
Y2hsYWdlbiBiaXMgenUgcnVuZCA4MC1tYWwgcHJvIFNla3VuZGUgbWl0IGRlbiBGbMO8Z2Vsbi4gU28ga8O2bm5lbiBzaWUgc29n
YXIgaW4gZGVyIEx1ZnQgc3RlaGVuLiJ9LHsiaWQiOjMxMiwiY2F0IjoidGllcmUiLCJxIjoiV2FzIHN0aW1tdCDDvGJlciBkYXMg
QXVnZSBkZXMgU3RyYXXDn2VzPyIsImEiOlsiRXMgaXN0IGdyw7bDn2VyIGFscyBzZWluIEdlaGlybiIsIkVzIGlzdCBrbGVpbmVy
IGFscyBlaW5lIEVyYnNlIiwiRXMgc2llaHQga2VpbmUgRmFyYmVuIiwiRXMgc2l0enQgYXVmIGRlciBTdGlybiJdLCJmYWN0Ijoi
TWl0IHJ1bmQgNSBjbSBEdXJjaG1lc3NlciBoYXQgZGVyIFN0cmF1w58gZGllIGdyw7bDn3RlbiBBdWdlbiBhbGxlciBMYW5kd2ly
YmVsdGllcmUuIn0seyJpZCI6MzEzLCJjYXQiOiJ0aWVyZSIsInEiOiJXYXMgaGFiZW4gRm9yc2NoZXIgw7xiZXIgS8O8aGUgaGVy
YXVzZ2VmdW5kZW4/IiwiYSI6WyJTaWUgaGFiZW4gYmVzdGUgRnJldW5kaW5uZW4iLCJTaWUga8O2bm5lbiBiaXMgMTAgesOkaGxl
biIsIlNpZSBlcmtlbm5lbiBzaWNoIGltIFNwaWVnZWwiLCJTaWUgdHLDpHVtZW4gbmllIl0sImZhY3QiOiJJbiBlaW5lciBTdHVk
aWUgKDIwMTMpIHdhcmVuIEvDvGhlIG1pdCBpaHJlciBMaWVibGluZ3NwYXJ0bmVyaW4gZGV1dGxpY2ggcnVoaWdlciDigJMgaWhy
IFB1bHMgd2FyIG5pZWRyaWdlciBhbHMgbmViZW4gZWluZXIgZnJlbWRlbiBLdWguIn0seyJpZCI6MzE0LCJjYXQiOiJ0aWVyZSIs
InEiOiJXZWxjaGVzIGhldXRlIGxlYmVuZGUgVGllciBpc3QgZWluZXIgZGVyIGVuZ3N0ZW4gVmVyd2FuZHRlbiBkZXMgVC1SZXg/
IiwiYSI6WyJEYXMgSHVobiIsIkRlciBXYXJhbiIsIkRpZSBTY2hsYW5nZSIsIkRlciBGcm9zY2giXSwiZmFjdCI6IlbDtmdlbCBz
dGFtbWVuIHZvbiBEaW5vc2F1cmllcm4gYWIuIEVpd2Vpw59yZXN0ZSBhdXMgZWluZW0gVC1SZXgtS25vY2hlbiDDpGhuZWx0ZW4g
YW0gZWhlc3RlbiBkZW5lbiB2b24gSMO8aG5lcm4gKDIwMDcpLiJ9LHsiaWQiOjMxNSwiY2F0IjoidGllcmUiLCJxIjoiV2FzIGdh
YiBlcyB6dWVyc3QgYXVmIGRlciBFcmRlOiBIYWllIG9kZXIgQsOkdW1lPyIsImEiOlsiSGFpZSIsIkLDpHVtZSIsIkJlaWRlIGds
ZWljaHplaXRpZyIsIktlaW5zIOKAkyB6dWVyc3Qga2FtIEdyYXMiXSwiZmFjdCI6IkhhaWUgZ2lidCBlcyBzZWl0IMO8YmVyIDQw
MCBNaWxsaW9uZW4gSmFocmVuLCBkaWUgZXJzdGVuIGVjaHRlbiBCw6R1bWUgZXJzdCBzZWl0IHJ1bmQgMzg1IE1pbGxpb25lbiBK
YWhyZW4uIn0seyJpZCI6MzE2LCJjYXQiOiJ0aWVyZSIsInEiOiJXaWUgYWx0IGvDtm5uZW4gR3LDtm5sYW5kaGFpZSB3ZXJkZW4/
IiwiYSI6WyJWZXJtdXRsaWNoIHJ1bmQgNDAwIEphaHJlIiwiRXR3YSAzMCBKYWhyZSIsIkV0d2EgODAgSmFocmUiLCJFdHdhIDE1
MCBKYWhyZSJdLCJmYWN0IjoiRGFzIGVyZ2FiIGVpbmUgVW50ZXJzdWNodW5nIGlocmVyIEF1Z2VubGluc2VuICgyMDE2KS4gU2ll
IHNpbmQgZGllIGxhbmdsZWJpZ3N0ZW4gYmVrYW5udGVuIFdpcmJlbHRpZXJlIOKAkyB1bmQgd2VyZGVuIGVyc3QgbWl0IGV0d2Eg
MTUwIEphaHJlbiBnZXNjaGxlY2h0c3JlaWYuIn0seyJpZCI6MzE3LCJjYXQiOiJ0aWVyZSIsInEiOiJXZWxjaGUgTcO8Y2tlbiBz
dGVjaGVuIE1lbnNjaGVuPyIsImEiOlsiTnVyIGRpZSBXZWliY2hlbiIsIk51ciBkaWUgTcOkbm5jaGVuIiwiQmVpZGUgZ2xlaWNo
IG9mdCIsIk51ciBqdW5nZSBNw7xja2VuIl0sImZhY3QiOiJEaWUgV2VpYmNoZW4gYnJhdWNoZW4gZGFzIEVpd2Vpw58gYXVzIGRl
bSBCbHV0IGbDvHIgaWhyZSBFaWVyLiBNw6RubmNoZW4gZXJuw6RocmVuIHNpY2ggdm9uIFBmbGFuemVuc8OkZnRlbi4ifSx7Imlk
IjozMTgsImNhdCI6InRpZXJlIiwicSI6IldhcyBrw7ZubmVuIEthdHplbiBuaWNodCBzY2htZWNrZW4/IiwiYSI6WyJTw7zDn2Vz
IiwiU2FsemlnZXMiLCJCaXR0ZXJlcyIsIlNhdXJlcyJdLCJmYWN0IjoiSWhuZW4gZmVobHQgZWluIGZ1bmt0aW9uaWVyZW5kZXMg
R2VuIGbDvHIgZGVuIFPDvMOfLVJlemVwdG9yLiBBbHMgcmVpbmUgRmxlaXNjaGZyZXNzZXIgYnJhdWNoZW4gc2llIGlobiBhdWNo
IG5pY2h0LiJ9LHsiaWQiOjMxOSwiY2F0IjoidGllcmUiLCJxIjoiV2FzIGlzdCBiZWkgamVkZW0gSHVuZCBlaW56aWdhcnRpZyDi
gJMgd2llIGVpbiBGaW5nZXJhYmRydWNrPyIsImEiOlsiRGVyIE5hc2VuYWJkcnVjayIsIkRpZSBGZWxsZmFyYmUiLCJEaWUgWmFo
bCBkZXIgWsOkaG5lIiwiRGllIFNjaHdhbnpsw6RuZ2UiXSwiZmFjdCI6IkRhcyBNdXN0ZXIgYXVzIFJpbGxlbiB1bmQgUHVua3Rl
biBhdWYgZGVyIE5hc2UgaXN0IGJlaSBqZWRlbSBIdW5kIGFuZGVycyDigJMgw6RobmxpY2ggd2llIHVuc2VyZSBGaW5nZXJhYmRy
w7xja2UuIn0seyJpZCI6MzIwLCJjYXQiOiJ0aWVyZSIsInEiOiJXYXJ1bSB3w6RsemVuIHNpY2ggU2Nod2VpbmUgc28gZ2VybiBp
bSBTY2hsYW1tPyIsImEiOlsiU2llIGvDtm5uZW4ga2F1bSBzY2h3aXR6ZW4iLCJXZWlsIHNpZSBEcmVjayBsaWViZW4iLCJXZWls
IFNjaGxhbW0gZ3V0IHNjaG1lY2t0IiwiVW0gRnV0dGVyIHp1IGZpbmRlbiJdLCJmYWN0IjoiU2Nod2VpbmUgaGFiZW4gbnVyIHNl
aHIgd2VuaWdlIFNjaHdlacOfZHLDvHNlbi4gRGVyIFNjaGxhbW0ga8O8aGx0IHVuZCBzY2jDvHR6dCBkaWUgSGF1dCB2b3IgU29u
bmUgdW5kIEluc2VrdGVuLiJ9LHsiaWQiOjMyMSwiY2F0IjoidGllcmUiLCJxIjoiV2llIHZpZWwgSG9uaWcgc2FtbWVsdCBlaW5l
IEFyYmVpdHNiaWVuZSBpbiBpaHJlbSBnYW56ZW4gTGViZW4/IiwiYSI6WyJFdHdhIDEvMTIgVGVlbMO2ZmZlbCIsIkV0d2EgZWlu
IEVzc2zDtmZmZWwiLCJFdHdhIGVpbiBHbGFzIiwiRXR3YSBlaW4gTGl0ZXIiXSwiZmFjdCI6IkbDvHIgZWluIGVpbnppZ2VzIEds
YXMgSG9uaWcgbcO8c3NlbiBCaWVuZW4genVzYW1tZW4gWmVobnRhdXNlbmRlIEtpbG9tZXRlciBmbGllZ2VuLiJ9LHsiaWQiOjMy
MiwiY2F0IjoidGllcmUiLCJxIjoiV2FzIGhhdCBkYXMgbcOkbm5saWNoZSBTY2huYWJlbHRpZXIgYW4gZGVuIEhpbnRlcmJlaW5l
bj8iLCJhIjpbIkdpZnRzcG9ybmUiLCJTYXVnbsOkcGZlIiwiU2Nod2ltbWZsb3NzZW4gYXVzIEZlbGwiLCJFaW5lIEJldXRlbHRh
c2NoZSJdLCJmYWN0IjoiRGFzIEdpZnQgaXN0IGbDvHIgTWVuc2NoZW4gbmljaHQgdMO2ZGxpY2gsIHZlcnVyc2FjaHQgYWJlciB0
YWdlbGFuZyBoZWZ0aWdlIFNjaG1lcnplbi4gVW5kIHVudGVyIFVWLUxpY2h0IGxldWNodGV0IHNlaW4gRmVsbCBibGF1Z3LDvG4u
In0seyJpZCI6MzIzLCJjYXQiOiJ0aWVyZSIsInEiOiJXZWxjaGUgRXJrbMOkcnVuZyBmw7xyIGRpZSBaZWJyYXN0cmVpZmVuIGlz
dCBkdXJjaCBWZXJzdWNoZSBhbSBiZXN0ZW4gYmVsZWd0PyIsImEiOlsiU2llIGhhbHRlbiBTdGVjaGZsaWVnZW4gYWIiLCJUYXJu
dW5nIGltIGhvaGVuIEdyYXMiLCJLw7xobHVuZyBkdXJjaCBMdWZ0d2lyYmVsIiwiRXJrZW5uZW4gZGVyIE11dHRlciJdLCJmYWN0
IjoiQnJlbXNlbiBsYW5kZW4gYXVmIFN0cmVpZmVuIHZpZWwgc2VsdGVuZXIuIERhcyB6ZWlndGVuIGF1Y2ggVmVyc3VjaGUgbWl0
IFBmZXJkZW4sIGRpZSBaZWJyYS1EZWNrZW4gdHJ1Z2VuICgyMDE5KS4ifSx7ImlkIjozMjQsImNhdCI6InRpZXJlIiwicSI6Ildl
bGNoZSBGYXJiZSBoYXQgZGllIEhhdXQgZWluZXMgRWlzYsOkcmVuPyIsImEiOlsiU2Nod2FyeiIsIldlacOfIiwiUm9zYSIsIkhl
bGxibGF1Il0sImZhY3QiOiJVbmQgZGFzIEZlbGwgaXN0IGVpZ2VudGxpY2ggZmFyYmxvcyB1bmQgZHVyY2hzY2hlaW5lbmQg4oCT
IGVzIHdpcmt0IG51ciB3ZWnDnywgd2VpbCBlcyBkYXMgTGljaHQgc3RyZXV0LiJ9LHsiaWQiOjMyNSwiY2F0IjoidGllcmUiLCJx
IjoiV2VsY2hlcyBUaWVyIGdpbHQgYWxzIOKAnmJpb2xvZ2lzY2ggdW5zdGVyYmxpY2jigJw/IiwiYSI6WyJFaW5lIGtsZWluZSBR
dWFsbGUiLCJEaWUgUmllc2Vuc2NoaWxka3LDtnRlIiwiRGVyIEdyw7ZubGFuZGhhaSIsIkRlciBIdW1tZXIiXSwiZmFjdCI6IkRp
ZSBRdWFsbGUgVHVycml0b3BzaXMgZG9ocm5paSBrYW5uIHNpY2ggYmVpIFN0cmVzcyB6dXLDvGNrIGluIGVpbiBKdWdlbmRzdGFk
aXVtIHZlcndhbmRlbG4g4oCTIHVuZCBzbyBpbSBQcmluemlwIGltbWVyIHdpZWRlciB2b24gdm9ybiBhbmZhbmdlbi4ifSx7Imlk
IjozMjYsImNhdCI6InRpZXJlIiwicSI6IldhcyBpc3QgZGVyIHLDtnRsaWNoZSDigJ5CbHV0c2Nod2Vpw5/igJwgdm9uIEZsdXNz
cGZlcmRlbj8iLCJhIjpbIkVpbiBuYXTDvHJsaWNoZXIgU29ubmVuc2NodXR6IiwiRWNodGVzIEJsdXQiLCJFaW4gWmVpY2hlbiB2
b24gV3V0IiwiQWJnZXN0b8OfZW5lIEhhdXQiXSwiZmFjdCI6IkRpZSBGbMO8c3NpZ2tlaXQgaXN0IHdlZGVyIEJsdXQgbm9jaCBT
Y2h3ZWnDny4gU2llIHNjaMO8dHp0IHZvciBVVi1TdHJhaGxlbiB1bmQgaGVtbXQgd29obCBhdWNoIEJha3Rlcmllbi4ifSx7Imlk
IjozMjcsImNhdCI6InRpZXJlIiwicSI6IldvcmFuIG9yaWVudGllcmVuIHNpY2ggbWFuY2hlIE1pc3Rrw6RmZXIgbmFjaHRzPyIs
ImEiOlsiQW4gZGVyIE1pbGNoc3RyYcOfZSIsIkFuIEdsw7xod8O8cm1jaGVuIiwiQW4gRmxlZGVybWF1c3J1ZmVuIiwiQW0gR2Vy
dWNoIGRlcyBNb25kZXMiXSwiZmFjdCI6Ik1pdCBrbGVpbmVuIE3DvHR6ZW4gw7xiZXIgZGVuIEF1Z2VuIHJvbGx0ZW4gc2llIGlo
cmUgS3VnZWxuIG5pY2h0IG1laHIgZ2VyYWRlYXVzLiBHZXRlc3RldCB3dXJkZSBzb2dhciBpbSBQbGFuZXRhcml1bSDigJMgZGFm
w7xyIGdhYiBlcyAyMDEzIGRlbiBJZy1Ob2JlbHByZWlzLiJ9LHsiaWQiOjMyOCwiY2F0IjoidGllcmUiLCJxIjoiV2FzIHBhc3Np
ZXJ0IG1pdCBkZW4gQXVnZW4gdm9uIFJlbnRpZXJlbiBpbSBXaW50ZXI/IiwiYSI6WyJJaHIgQXVnZW5oaW50ZXJncnVuZCB3aXJk
IGJsYXUiLCJTaWUgd2VyZGVuIHJvdCIsIlNpZSBzY2hsaWXDn2VuIHNpY2ggaGFsYiIsIlNpZSB3ZXJkZW4ga2xlaW5lciJdLCJm
YWN0IjoiRWluZSByZWZsZWt0aWVyZW5kZSBTY2hpY2h0IGltIEF1Z2Ugd2VjaHNlbHQgdm9uIEdvbGQgenUgQmxhdS4gU28gc2Vo
ZW4gUmVudGllcmUgaW0gZHVua2xlbiBhcmt0aXNjaGVuIFdpbnRlciBiZXNzZXIuIn0seyJpZCI6MzI5LCJjYXQiOiJ0aWVyZSIs
InEiOiJXYXMgw7xiZXJsZWJ0ZW4gQsOkcnRpZXJjaGVuIDIwMDcgYWxzIGVyc3RlIGJla2FubnRlIFRpZXJlPyIsImEiOlsiRGFz
IFdlbHRhbGwg4oCTIGdhbnogb2huZSBTY2h1dHoiLCJFaW5lbiBWdWxrYW5hdXNicnVjaCIsIkVpbmVuIEF0b210ZXN0IiwiRWlu
ZW4gQmxpdHplaW5zY2hsYWciXSwiZmFjdCI6IkRpZSB3aW56aWdlbiBUaWVyY2hlbiBmbG9nZW4gYXVmIGVpbmVtIFNhdGVsbGl0
ZW4gbWl0IHVuZCDDvGJlcnN0YW5kZW4gVmFrdXVtIHVuZCBrb3NtaXNjaGUgU3RyYWhsdW5nIOKAkyBlaW5pZ2Ugc29nYXIgZGll
IFVWLVN0cmFobHVuZyBkZXIgU29ubmUuIn0seyJpZCI6MzMwLCJjYXQiOiJ0aWVyZSIsInEiOiJXaWUgdmllbGUgR2VoaXJuZSBo
YXQgZWluIFNlZXN0ZXJuPyIsImEiOlsiS2VpbnMiLCJFaW5zIiwiRsO8bmYsIGVpbnMgcHJvIEFybSIsIlp3ZWkiXSwiZmFjdCI6
IkVpbiBOZXJ2ZW5yaW5nIHVuZCBOZXJ2ZW5zdHLDpG5nZSBpbiBkZW4gQXJtZW4gc3RldWVybiBpaG4uIEFuIGRlbiBBcm1zcGl0
emVuIHNpdHplbiBhdcOfZXJkZW0gZWluZmFjaGUgQXVnZW4uIn0seyJpZCI6MzMxLCJjYXQiOiJ0aWVyZSIsInEiOiJXYXMgdHVu
IFJhdHRlbiwgd2VubiBtYW4gc2llIGtpdHplbHQ/IiwiYSI6WyJTaWUg4oCebGFjaGVu4oCcIGltIFVsdHJhc2NoYWxsIiwiU2ll
IGJlacOfZW4gc29mb3J0IiwiU2llIHN0ZWxsZW4gc2ljaCB0b3QiLCJTaWUgcGZlaWZlbiBsYXV0Il0sImZhY3QiOiJEYXMgS2lj
aGVybiBpc3QgZsO8ciBNZW5zY2hlbiBuaWNodCBow7ZyYmFyLiBHZWtpdHplbHRlIFJhdHRlbiBzdWNoZW4gc29nYXIgZ2V6aWVs
dCBkaWUgSGFuZCwgZGllIHNpZSBraXR6ZWx0LiJ9LHsiaWQiOjMzMiwiY2F0IjoidGllcmUiLCJxIjoiV2FzIG1hY2hlbiBtw6Ru
bmxpY2hlIEZsdXNzcGZlcmRlIG1pdCBpaHJlbSBLb3Q/IiwiYSI6WyJTaWUgdmVydGVpbGVuIGlobiBtaXQgZGVtIFNjaHdhbnoi
LCJTaWUgdmVyZ3JhYmVuIGlobiIsIlNpZSBmcmVzc2VuIGlobiIsIlNpZSBiYXVlbiBkYW1pdCBOZXN0ZXIiXSwiZmFjdCI6IkJl
aW0gS290ZW4gd2VkZWxuIHNpZSBtaXQgZGVtIFNjaHdhbnogd2llIG1pdCBlaW5lbSBQcm9wZWxsZXIgdW5kIHZlcnRlaWxlbiBh
bGxlcyBpbSBVbWtyZWlzIOKAkyBzbyBtYXJraWVyZW4gc2llIGlociBSZXZpZXIuIn0seyJpZCI6MzMzLCJjYXQiOiJ0aWVyZSIs
InEiOiJXbyB2ZXJicmluZ3QgZGVyIFBlcmxmaXNjaCBnZXJuIGRlbiBUYWc/IiwiYSI6WyJJbSBIaW50ZXJuIGVpbmVyIFNlZWd1
cmtlIiwiSW0gTWF1bCBlaW5lcyBIYWlzIiwiSW0gQmF1Y2ggZWluZXMgV2FscyIsIlVudGVyIFNlZXJvc2VuIl0sImZhY3QiOiJE
ZXIgc2NobGFua2UgRmlzY2ggc2NobMO8cGZ0IG1pdCBkZW0gU2Nod2FueiB2b3JhbiBpbiBkZW4gQWZ0ZXIgZGVyIFNlZWd1cmtl
IHVuZCBrb21tdCBuYWNodHMgenVtIEZyZXNzZW4gaGVyYXVzLiJ9LHsiaWQiOjMzNCwiY2F0IjoidGllcmUiLCJxIjoiV2llIGF0
bWV0IGRpZSBhdXN0cmFsaXNjaGUgRml0enJveS1TY2hpbGRrcsO2dGUgdW50ZXIgV2Fzc2VyPyIsImEiOlsiw5xiZXIgaWhyZW4g
SGludGVybiIsIsOcYmVyIGRpZSBIYXV0IGFtIFBhbnplciIsIsOcYmVyIEtpZW1lbiBhbSBIYWxzIiwiw5xiZXIgZGllIE9ocmVu
Il0sImZhY3QiOiLDnGJlciBkaWUgS2xvYWtlIG5pbW10IHNpZSBTYXVlcnN0b2ZmIGF1cyBkZW0gV2Fzc2VyIGF1ZiB1bmQga2Fu
biBzbyBzZWhyIGxhbmdlIGFidGF1Y2hlbi4ifSx7ImlkIjozMzUsImNhdCI6InRpZXJlIiwicSI6IldpZSB2aWVsZSBCZWluZSBo
YXQgZGVyIFRhdXNlbmRmw7zDn2VyIG1pdCBkZW4gbWVpc3RlbiBCZWluZW4sIGRlciBqZSBnZWZ1bmRlbiB3dXJkZT8iLCJhIjpb
IjEuMzA2IiwiMTAwIiwiNzUwIiwiMS4wMDAiXSwiZmFjdCI6IkRpZSAyMDIxIGluIEF1c3RyYWxpZW4gZW50ZGVja3RlIEFydCBs
ZWJ0IHRpZWYgdW50ZXIgZGVyIEVyZGUuIFNpZSBpc3QgZGVyIGVyc3RlIGJla2FubnRlIOKAnlRhdXNlbmRmw7zDn2Vy4oCcLCBk
ZXIgd2lya2xpY2ggw7xiZXIgMS4wMDAgQmVpbmUgaGF0IOKAkyBkZXIgYWx0ZSBSZWtvcmQgbGFnIGJlaSA3NTAuIn0seyJpZCI6
MzM2LCJjYXQiOiJ0aWVyZSIsInEiOiJXYXMgc3BlaWNoZXJ0IGVpbiBLYW1lbCBpbiBzZWluZW0gSMO2Y2tlcj8iLCJhIjpbIkZl
dHQiLCJXYXNzZXIiLCJMdWZ0IiwiTWlsY2giXSwiZmFjdCI6IkRhcyBGZXR0IGlzdCBlaW5lIEVuZXJnaWVyZXNlcnZlLiBPaG5l
IFdhc3NlciBrb21tZW4gS2FtZWxlIGxhbmdlIGF1cywgd2VpbCBpaHIgS8O2cnBlciBlcyBleHRyZW0gZ3V0IHNwYXJ0LiJ9LHsi
aWQiOjMzNywiY2F0IjoidGllcmUiLCJxIjoiU2luZCBGbGVkZXJtw6R1c2UgYmxpbmQ/IiwiYSI6WyJOZWluLCBzaWUga8O2bm5l
biBzZWhlbiIsIkphLCBhbGxlIiwiSmEsIGFiZXIgbnVyIGRpZSBrbGVpbmVuIiwiTnVyIHRhZ3PDvGJlciJdLCJmYWN0IjoiQWxs
ZSBGbGVkZXJtw6R1c2Uga8O2bm5lbiBzZWhlbi4gVmllbGUgb3JpZW50aWVyZW4gc2ljaCBpbSBEdW5rZWxuIHp1c8OkdHpsaWNo
IG1pdCBVbHRyYXNjaGFsbC1FY2hvcy4ifSx7ImlkIjozMzgsImNhdCI6InRpZXJlIiwicSI6IldpZSBsYW5nZSBrw7ZubmVuIHNp
Y2ggR29sZGZpc2NoZSBldHdhcyBtZXJrZW4/IiwiYSI6WyJNZWhyZXJlIE1vbmF0ZSIsIjMgU2VrdW5kZW4iLCIxIE1pbnV0ZSIs
IkdhciBuaWNodCJdLCJmYWN0IjoiR29sZGZpc2NoZSBsYXNzZW4gc2ljaCBhdWYgTGljaHRzaWduYWxlIG9kZXIgVMO2bmUgdHJh
aW5pZXJlbiDigJMgdW5kIGVyaW5uZXJuIHNpY2ggbm9jaCBNb25hdGUgc3DDpHRlciBkYXJhbi4ifSx7ImlkIjozMzksImNhdCI6
InRpZXJlIiwicSI6IkJlZ2VoZW4gTGVtbWluZ2UgTWFzc2Vuc2VsYnN0bW9yZD8iLCJhIjpbIk5laW4sIGVpbiBGaWxtIGhhdCBk
YXMgaW5zemVuaWVydCIsIkphLCBhbGxlIHBhYXIgSmFocmUiLCJKYSwgYmVpIEZ1dHRlcm1hbmdlbCIsIk51ciBpbiBOb3J3ZWdl
biJdLCJmYWN0IjoiRsO8ciBkaWUgRGlzbmV5LURva3Ug4oCeV2Vpw59lIFdpbGRuaXPigJwgKDE5NTgpIHd1cmRlbiBMZW1taW5n
ZSDDvGJlciBlaW5lIEtsaXBwZSBpbnMgV2Fzc2VyIGdldHJpZWJlbi4gRGVuIE15dGhvcyBnYWIgZXMgYWJlciBzY2hvbiB2b3Jo
ZXIuIn0seyJpZCI6MzQwLCJjYXQiOiJ0aWVyZSIsInEiOiJXb3JhdWYgcmVhZ2llcnQgZGVyIFN0aWVyIGJlaW0gU3RpZXJrYW1w
Ziwgd2VubiBkYXMgcm90ZSBUdWNoIGdlc2Nod2Vua3Qgd2lyZD8iLCJhIjpbIkF1ZiBkaWUgQmV3ZWd1bmciLCJBdWYgZGllIEZh
cmJlIFJvdCIsIkF1ZiBkZW4gR2VydWNoIiwiQXVmIGRhcyBSYXNjaGVsbiJdLCJmYWN0IjoiUmluZGVyIGvDtm5uZW4gUm90IHVu
ZCBHcsO8biBrYXVtIHVudGVyc2NoZWlkZW4uIEVpbiBibGF1ZXMgb2RlciB3ZWnDn2VzIFR1Y2ggd8O8cmRlIGdlbmF1c28gd2ly
a2VuIOKAkyBlbnRzY2hlaWRlbmQgaXN0IGRhcyBXZWRlbG4uIn0seyJpZCI6MzQxLCJjYXQiOiJ0aWVyZSIsInEiOiJXYXMgdW50
ZXJzdWNodGVuIEZvcnNjaGVyIGFuIGRlciBLw7ZobGVyc2NoaWxka3LDtnRlIOKAkyB1bmQgYmVrYW1lbiBkYWbDvHIgMjAxMSBk
ZW4gSWctTm9iZWxwcmVpcz8iLCJhIjpbIk9iIEfDpGhuZW4gYW5zdGVja2VuZCBpc3QiLCJPYiBzaWUgc2NobmVsbGVyIGFscyBl
aW4gSGFzZSBpc3QiLCJPYiBzaWUgTXVzaWsgbWFnIiwiT2Igc2llIHRyw6R1bXQiXSwiZmFjdCI6IkVyZ2VibmlzOiBCZWkgZGll
c2VuIFNjaGlsZGtyw7Z0ZW4gaXN0IEfDpGhuZW4gb2ZmZW5iYXIgbmljaHQgYW5zdGVja2VuZC4gQmVpIE1lbnNjaGVuIHVuZCBT
Y2hpbXBhbnNlbiBkYWdlZ2VuIHNjaG9uLiJ9LHsiaWQiOjM0MiwiY2F0IjoidGllcmUiLCJxIjoiV2llIHRyaW5rdCBlaW5lIEth
dHplPyIsImEiOlsiU2llIHppZWh0IG1pdCBkZXIgWnVuZ2UgZWluZSBXYXNzZXJzw6R1bGUgaG9jaCIsIlNpZSBzY2jDtnBmdCBt
aXQgZGVyIFp1bmdlIHdpZSBlaW4gTMO2ZmZlbCIsIlNpZSBzYXVndCBkYXMgV2Fzc2VyIGFuIiwiU2llIHRhdWNodCBkaWUgU2No
bmF1emUgZWluIl0sImZhY3QiOiJEaWUgWnVuZ2Vuc3BpdHplIGJlcsO8aHJ0IG51ciBrdXJ6IGRpZSBPYmVyZmzDpGNoZSB1bmQg
cmVpw590IGRhcyBXYXNzZXIgYmxpdHpzY2huZWxsIG1pdCBuYWNoIG9iZW4g4oCTIHJ1bmQgdmllcm1hbCBwcm8gU2VrdW5kZS4i
fSx7ImlkIjozNDMsImNhdCI6InRpZXJlIiwicSI6IldpZSB2aWVsZSBaw6RobmUgaGF0IGVpbmUgU2NobmVja2U/IiwiYSI6WyJU
YXVzZW5kZSIsIktlaW5lbiIsIkdlbmF1IDMyIiwiRXR3YSAxMCJdLCJmYWN0IjoiQXVmIGlocmVyIFJhc3BlbHp1bmdlIHNpdHpl
biB3aW56aWdlIFrDpGhuY2hlbiBpbiB2aWVsZW4gUmVpaGVuIOKAkyBiZWkgbWFuY2hlbiBBcnRlbiDDvGJlciAxMC4wMDAuIEFi
Z2VudXR6dGUgd2VyZGVuIGxhdWZlbmQgZXJzZXR6dC4ifSx7ImlkIjozNDQsImNhdCI6InRpZXJlIiwicSI6IldhcyBpc3QgZGFz
IGxhbmdlIOKAnkhvcm7igJwgZGVzIE5hcndhbHM/IiwiYSI6WyJFaW4gWmFobiIsIkVpbiBOYXNlbmtub2NoZW4iLCJFaW4gSG9y
biBhdXMgS2VyYXRpbiIsIkVpbmUgdW1nZWJhdXRlIEZsb3NzZSJdLCJmYWN0IjoiTWVpc3QgaGFiZW4gaWhuIG51ciBkaWUgTcOk
bm5jaGVuLCB1bmQgZXIga2FubiBydW5kIDMgTWV0ZXIgbGFuZyB3ZXJkZW4uIEltIE1pdHRlbGFsdGVyIHd1cmRlIGVyIGFscyDi
gJ5FaW5ob3JuLUhvcm7igJwgdGV1ZXIgdmVya2F1ZnQuIn0seyJpZCI6NDAxLCJjYXQiOiJlc3NlbiIsInEiOiJCb3RhbmlzY2gg
Z2VzZWhlbiBpc3QgZGllIEJhbmFuZSBlaW5lIOKApiIsImEiOlsi4oCmIEJlZXJlIiwi4oCmIE51c3MiLCLigKYgU3RlaW5mcnVj
aHQiLCLigKYgS2Fwc2VsZnJ1Y2h0Il0sImZhY3QiOiJEaWUgRXJkYmVlcmUgZGFnZWdlbiBpc3QgYm90YW5pc2NoIGdhciBrZWlu
ZSBCZWVyZSwgc29uZGVybiBlaW5lIFNhbW1lbG51c3NmcnVjaHQg4oCTIGRpZSBrbGVpbmVuIGdlbGJlbiBQw7xua3RjaGVuIHNp
bmQgZGllIGVpZ2VudGxpY2hlbiBGcsO8Y2h0ZS4ifSx7ImlkIjo0MDIsImNhdCI6ImVzc2VuIiwicSI6IkVyZG7DvHNzZSBzaW5k
IGJvdGFuaXNjaCBnZXNlaGVuIGtlaW5lIE7DvHNzZSwgc29uZGVybiDigKYiLCJhIjpbIuKApiBIw7xsc2VuZnLDvGNodGUiLCLi
gKYgUGFsbWVuc2FtZW4iLCLigKYgV3VyemVsa25vbGxlbiIsIuKApiBCZWVyZW4iXSwiZmFjdCI6IlNpZSBzaW5kIG1pdCBFcmJz
ZW4gdW5kIEJvaG5lbiB2ZXJ3YW5kdC4gRGllIEZyw7xjaHRlIHJlaWZlbiB1bnRlciBkZXIgRXJkZS4ifSx7ImlkIjo0MDMsImNh
dCI6ImVzc2VuIiwicSI6IldpZSBsYW5nZSBpc3QgSG9uaWcgaGFsdGJhciwgd2VubiBlciBndXQgdmVyc2NobG9zc2VuIGlzdD8i
LCJhIjpbIlByYWt0aXNjaCB1bmJlZ3Jlbnp0IiwiRXR3YSAzIE1vbmF0ZSIsIkV0d2EgMSBKYWhyIiwiRXR3YSA1IEphaHJlIl0s
ImZhY3QiOiJXZW5pZyBXYXNzZXIsIHZpZWwgWnVja2VyIHVuZCBldHdhcyBTw6R1cmUg4oCTIGRhcmluIGvDtm5uZW4gS2VpbWUg
a2F1bSDDvGJlcmxlYmVuLiBXaXJkIGVyIGZlc3QgdW5kIGtyaXN0YWxsaW4sIGlzdCBlciB0cm90emRlbSBuaWNodCB2ZXJkb3Ji
ZW4uIn0seyJpZCI6NDA0LCJjYXQiOiJlc3NlbiIsInEiOiJBbHMgd2FzIHd1cmRlbiBUb21hdGVuIDE4MzQgaW4gZGVuIFVTQSB2
ZXJrYXVmdD8iLCJhIjpbIkFscyBNZWRpemluIGluIFBpbGxlbmZvcm0iLCJBbHMgVmllaGZ1dHRlciIsIkFscyBTY2htdWNrIiwi
QWxzIEbDpHJiZW1pdHRlbCJdLCJmYWN0IjoiRWluIEFyenQgcHJpZXMgVG9tYXRlbiBhbHMgSGVpbG1pdHRlbCBhbiDigJMgZXMg
Zm9sZ3RlIGVpbiBCb29tIHZvbiDigJ5Ub21hdGVucGlsbGVu4oCcLiBNYW5jaGUgZGF2b24gZW50aGllbHRlbiBnYXIga2VpbmUg
VG9tYXRlbi4ifSx7ImlkIjo0MDUsImNhdCI6ImVzc2VuIiwicSI6IldhcyB3YXIgaW4gZGVuIEFuZmFuZ3NqYWhyZW4gaW4gQ29j
YS1Db2xhIGVudGhhbHRlbj8iLCJhIjpbIktva2FpbiIsIkFsa29ob2wiLCJPcGl1bSIsIkFic2ludGgiXSwiZmFjdCI6IkJpcyBl
dHdhIDE5MDMgc3RlY2t0ZSBldHdhcyBLb2thaW4gYXVzIEtva2EtQmzDpHR0ZXJuIGRyaW4uIEhldXRlIHdlcmRlbiBlbnRrb2th
aW5pc2llcnRlIEJsw6R0dGVyIGFscyBBcm9tYSB2ZXJ3ZW5kZXQuIn0seyJpZCI6NDA2LCJjYXQiOiJlc3NlbiIsInEiOiJXbyB3
dXJkZSBkaWUgTGltb25hZGUgRmFudGEgdXJzcHLDvG5nbGljaCBlcmZ1bmRlbj8iLCJhIjpbIkluIERldXRzY2hsYW5kIiwiSW4g
ZGVuIFVTQSIsIkluIEl0YWxpZW4iLCJJbiBTcGFuaWVuIl0sImZhY3QiOiJJbSBad2VpdGVuIFdlbHRrcmllZyBrYW0ga2VpbiBD
b2xhLVNpcnVwIG1laHIgYW4uIERlc2hhbGIgZW50d2lja2VsdGUgQ29jYS1Db2xhIGluIERldXRzY2hsYW5kIDE5NDAgZWluZSBM
aW1vIGF1cyBNb2xrZSB1bmQgQXBmZWxyZXN0ZW4uIERpZSBPcmFuZ2VuLUZhbnRhIGthbSBlcnN0IDE5NTUgYXVzIEl0YWxpZW4u
In0seyJpZCI6NDA3LCJjYXQiOiJlc3NlbiIsInEiOiJXb2bDvHIgc3RlaHQgZGVyIE5hbWUgSEFSSUJPPyIsImEiOlsiSGFucyBS
aWVnZWwgQm9ubiIsIkhhcnRlIFJpZWdlbCBCb25ib25zIiwiSGFtYnVyZ2VyIFJpZXNlbi1Cb25ib25zIiwiSGFyemVyIFLDvGJl
bmJvbmJvbnMiXSwiZmFjdCI6IkhhbnMgUmllZ2VsIGdyw7xuZGV0ZSBkaWUgRmlybWEgMTkyMCBpbiBCb25uLiAxOTIyIGVyZmFu
ZCBlciBkZW4g4oCeVGFuemLDpHJlbuKAnCDigJMgZGVuIFZvcmzDpHVmZXIgZGVyIEdvbGRiw6RyZW4uIn0seyJpZCI6NDA4LCJj
YXQiOiJlc3NlbiIsInEiOiJXZXIgZ2lsdCBhbHMgRXJmaW5kZXJpbiBkZXIgQ3Vycnl3dXJzdD8iLCJhIjpbIkhlcnRhIEhldXdl
ciIsIkxlbmEgQnLDvGNrZXIiLCJLw6R0aGUgS3J1c2UiLCJNYXJnYXJldGUgU3RlaWZmIl0sImZhY3QiOiJBbSA0LiBTZXB0ZW1i
ZXIgMTk0OSB2ZXJrYXVmdGUgc2llIGRpZSBlcnN0ZSBhbiBpaHJlbSBJbWJpc3MgaW4gQmVybGluLUNoYXJsb3R0ZW5idXJnLiBM
ZW5hIEJyw7xja2VyIGlzdCBlaW5lIFJvbWFuZmlndXIsIGRpZSBpbiBIYW1idXJnIGRpZSBDdXJyeXd1cnN0IGVyZnVuZGVuIGhh
YmVuIHNvbGwuIn0seyJpZCI6NDA5LCJjYXQiOiJlc3NlbiIsInEiOiJXZWxjaGUgZHJlaSBadXRhdGVuIGVybGF1YnRlIGRhcyBi
YXllcmlzY2hlIFJlaW5oZWl0c2dlYm90IHZvbiAxNTE2IGbDvHIgQmllcj8iLCJhIjpbIldhc3NlciwgR2Vyc3RlLCBIb3BmZW4i
LCJXYXNzZXIsIEhlZmUsIEhvcGZlbiIsIldhc3NlciwgV2VpemVuLCBIb3BmZW4iLCJNYWx6LCBIZWZlLCBadWNrZXIiXSwiZmFj
dCI6IkhlZmUgc3RhbmQgbmljaHQgZHJpbiDigJMgaWhyZSBSb2xsZSBiZWltIEJyYXVlbiB3YXIgbm9jaCB1bmJla2FubnQuIEhl
dXRlIHNpbmQgV2Fzc2VyLCBNYWx6LCBIb3BmZW4gdW5kIEhlZmUgZXJsYXVidC4ifSx7ImlkIjo0MTAsImNhdCI6ImVzc2VuIiwi
cSI6IldhcyB3dXJkZSBiZWltIGFsbGVyZXJzdGVuIE9rdG9iZXJmZXN0IDE4MTAgZ2VmZWllcnQ/IiwiYSI6WyJFaW5lIGvDtm5p
Z2xpY2hlIEhvY2h6ZWl0IiwiRGFzIEVuZGUgZGVyIEVybnRlIiwiRWluIFNpZWcgw7xiZXIgTmFwb2xlb24iLCJEaWUgRXJmaW5k
dW5nIGRlcyBXZWnDn2JpZXJzIl0sImZhY3QiOiJLcm9ucHJpbnogTHVkd2lnIGhlaXJhdGV0ZSBQcmluemVzc2luIFRoZXJlc2Ug
4oCTIGRhaGVyIGRlciBOYW1lIOKAnlRoZXJlc2llbndpZXNl4oCcLiBIw7ZoZXB1bmt0IHdhciBkYW1hbHMgZWluIFBmZXJkZXJl
bm5lbi4ifSx7ImlkIjo0MTEsImNhdCI6ImVzc2VuIiwicSI6IldhcyB0cmlua2VuIGRpZSBEZXV0c2NoZW4gcHJvIEtvcGYgbWVo
cjogS2FmZmVlIG9kZXIgQmllcj8iLCJhIjpbIkthZmZlZSIsIkJpZXIiLCJFdHdhIGdsZWljaCB2aWVsIiwiSmUgbmFjaCBKYWhy
IG1hbCBzbywgbWFsIHNvIl0sImZhY3QiOiJCZWltIEthZmZlZSBzaW5kIGVzIHJ1bmQgMTYwIExpdGVyIHBybyBLb3BmIHVuZCBK
YWhyLCBiZWltIEJpZXIgaW56d2lzY2hlbiBkZXV0bGljaCB1bnRlciAxMDAgTGl0ZXIuIn0seyJpZCI6NDEyLCJjYXQiOiJlc3Nl
biIsInEiOiJXYXJ1bSBrYW5uIGZyaXNjaGUgQW5hbmFzIGF1ZiBkZXIgWnVuZ2Uga3JpYmJlbG4gb2RlciBicmVubmVuPyIsImEi
OlsiRWluIEVuenltIHplcnNldHp0IEVpd2Vpw58iLCJXZWdlbiBkZXIgS29obGVuc8OkdXJlIiwiV2VnZW4gd2luemlnZXIgSMOk
cmNoZW4iLCJXZWdlbiBTcHVyZW4gdm9uIEFsa29ob2wiXSwiZmFjdCI6IkRhcyBFbnp5bSBCcm9tZWxhaW4gYmF1dCBFaXdlacOf
ZSBhYiDigJMgZWluIGJpc3NjaGVuIGF1Y2ggZGllIE11bmRzY2hsZWltaGF1dC4gRGVzaGFsYiB3aXJkIFdhY2tlbHB1ZGRpbmcg
bWl0IGZyaXNjaGVyIEFuYW5hcyBhdWNoIG5pY2h0IGZlc3QuIn0seyJpZCI6NDEzLCJjYXQiOiJlc3NlbiIsInEiOiJXYXMgaGls
ZnQgYW0gYmVzdGVuIGdlZ2VuIGRhcyBCcmVubmVuIG5hY2ggc2NoYXJmZW0gQ2hpbGk/IiwiYSI6WyJNaWxjaCIsIldhc3NlciIs
IkJpZXIiLCJDb2xhIl0sImZhY3QiOiJEYXMgc2NoYXJmZSBDYXBzYWljaW4gbMO2c3Qgc2ljaCBpbiBGZXR0IHVuZCB3aXJkIHZv
bSBNaWxjaGVpd2Vpw58gQ2FzZWluIGdlYnVuZGVuLiBXYXNzZXIgdmVydGVpbHQgZGllIFNjaMOkcmZlIGVoZXIgbnVyLiJ9LHsi
aWQiOjQxNCwiY2F0IjoiZXNzZW4iLCJxIjoiV2FydW0gbWFjaHQgVsO2Z2VsbiBzY2hhcmZlciBDaGlsaSBuaWNodHMgYXVzPyIs
ImEiOlsiU2llIHNww7xyZW4gQ2Fwc2FpY2luIG5pY2h0IiwiU2llIHNjaGx1Y2tlbiBvaG5lIHp1IGthdWVuIiwiU2llIGhhYmVu
IGtlaW5lIFp1bmdlIiwiU2llIHRyaW5rZW4gZGFuYWNoIHZpZWwiXSwiZmFjdCI6IklocmUgU2NobWVyenJlemVwdG9yZW4gcmVh
Z2llcmVuIG5pY2h0IGF1ZiBDYXBzYWljaW4uIFNvIHZlcmJyZWl0ZW4gVsO2Z2VsIGRpZSBDaGlsaXNhbWVuIOKAkyBTw6R1Z2V0
aWVyZSB3w7xyZGVuIHNpZSB6ZXJrYXVlbi4ifSx7ImlkIjo0MTUsImNhdCI6ImVzc2VuIiwicSI6IldlbGNoZSBGYXJiZSBoYXR0
ZW4gS2Fyb3R0ZW4gdXJzcHLDvG5nbGljaCBtZWlzdD8iLCJhIjpbIkxpbGEgb2RlciBnZWxiIiwiT3JhbmdlIiwiQmxhdSIsIlJv
dC13ZWnDnyBnZXN0cmVpZnQiXSwiZmFjdCI6Ik9yYW5nZSBLYXJvdHRlbiB3dXJkZW4gZXJzdCBpbSAxNi4gdW5kIDE3LiBKYWhy
aHVuZGVydCBpbiBkZW4gTmllZGVybGFuZGVuIGdlesO8Y2h0ZXQgdW5kIHNldHp0ZW4gc2ljaCBkYW5hY2ggZHVyY2guIn0seyJp
ZCI6NDE2LCJjYXQiOiJlc3NlbiIsInEiOiJNaXQgd2VsY2hlbSBFcmxhc3Mgb3JkbmV0ZSBGcmllZHJpY2ggZGVyIEdyb8OfZSAx
NzU2IGRlbiBBbmJhdSBlaW5lciBQZmxhbnplIGFuPyIsImEiOlsiS2FydG9mZmVsYmVmZWhsIiwiUsO8YmVuYmVmZWhsIiwiV2Vp
emVuZXJsYXNzIiwiS29obHZlcm9yZG51bmciXSwiZmFjdCI6IkRpZSBLYXJ0b2ZmZWwgc29sbHRlIEh1bmdlcnNuw7Z0ZSB2ZXJo
aW5kZXJuLiBCaXMgaGV1dGUgbGVnZW4gQmVzdWNoZXIgS2FydG9mZmVsbiBhdWYgc2VpbiBHcmFiIGluIFBvdHNkYW0uIn0seyJp
ZCI6NDE3LCJjYXQiOiJlc3NlbiIsInEiOiJXYXJ1bSB3dXJkZSAxOTQ2IGluIEl0YWxpZW4gZGVyIFZvcmzDpHVmZXIgdm9uIE51
dGVsbGEgZXJmdW5kZW4/IiwiYSI6WyJLYWthbyB3YXIga25hcHAgdW5kIHRldWVyIiwiSGFzZWxuw7xzc2Ugd2FyZW4gdmVyYm90
ZW4iLCJBbHMgTWVkaXppbiBmw7xyIEtpbmRlciIsIkFscyBQcm92aWFudCBmw7xyIFNvbGRhdGVuIl0sImZhY3QiOiJQaWV0cm8g
RmVycmVybyBzdHJlY2t0ZSBkaWUgd2VuaWdlIFNjaG9rb2xhZGUgbWl0IEhhc2VsbsO8c3NlbiBhdXMgZGVtIFBpZW1vbnQg4oCT
IHp1ZXJzdCBhbHMgZmVzdGUgTWFzc2UgenVtIFNjaG5laWRlbi4gTnV0ZWxsYSBoZWnDn3Qgc2llIHNlaXQgMTk2NC4ifSx7Imlk
Ijo0MTgsImNhdCI6ImVzc2VuIiwicSI6IkJpcyB3YW5uIHNvbGwgbWFuIGVpbmUgV2Vpw593dXJzdCB0cmFkaXRpb25lbGwgZ2Vn
ZXNzZW4gaGFiZW4/IiwiYSI6WyJCaXMgMTIgVWhyIG1pdHRhZ3MiLCJCaXMgU29ubmVuYXVmZ2FuZyIsIkJpcyAxOCBVaHIiLCJC
aXMgTWl0dGVybmFjaHQiXSwiZmFjdCI6IkZyw7xoZXIgZ2FiIGVzIGtlaW5lIEvDvGhsdW5nLiBEaWUgbW9yZ2VucyBmcmlzY2gg
Z2VtYWNodGVuIFfDvHJzdGUgc29sbHRlbiDigJ5kYXMgWnfDtmxmdWhybMOkdXRlbiBuaWNodCBow7ZyZW7igJwsIGRhbWl0IHNp
ZSBuaWNodCB2ZXJkZXJiZW4uIn0seyJpZCI6NDE5LCJjYXQiOiJlc3NlbiIsInEiOiJXb2hlciBzdGFtbXQgZGFzIFdvcnQg4oCe
U2Fsw6Ry4oCcIGbDvHIgR2VoYWx0PyIsImEiOlsiVm9uIGxhdGVpbmlzY2gg4oCec2Fs4oCcIChTYWx6KSIsIlZvbiDigJ5TYWhu
ZeKAnCIsIlZvbiDigJ5TZWxsZXJpZeKAnCIsIlZvbiDigJ5TYWFs4oCcIl0sImZhY3QiOiJMYXRlaW5pc2NoIOKAnnNhbGFyaXVt
4oCcIGtvbW10IHZvbiDigJ5zYWzigJwuIFdpZSBnZW5hdSBlcyBtaXQgU2FseiB6dXNhbW1lbmhpbmcsIGlzdCB1bmtsYXIg4oCT
IGRhc3MgcsO2bWlzY2hlIFNvbGRhdGVuIGluIFNhbHogYmV6YWhsdCB3dXJkZW4sIGlzdCBuaWNodCBiZWxlZ3QuIn0seyJpZCI6
NDIwLCJjYXQiOiJlc3NlbiIsInEiOiJXYXMgc2luZCBLYWZmZWVib2huZW4gZWlnZW50bGljaD8iLCJhIjpbIkRpZSBTYW1lbiBl
aW5lciBLaXJzY2hlIiwiR2V0cm9ja25ldGUgQm9obmVuIiwiTsO8c3NlIGVpbmVzIFN0cmF1Y2hzIiwiV3VyemVsa25vbGxlbiJd
LCJmYWN0IjoiRGllIEthZmZlZWtpcnNjaGUgaXN0IGVpbmUgcm90ZSBTdGVpbmZydWNodC4gSW4gamVkZXIgc3RlY2tlbiBtZWlz
dCB6d2VpIFNhbWVuIOKAkyBkaWUg4oCeQm9obmVu4oCcLiJ9LHsiaWQiOjQyMSwiY2F0IjoiZXNzZW4iLCJxIjoiV296dSBkaWVu
dCBkZXIgS2FmZmVlcGZsYW56ZSBkYXMgS29mZmVpbiB2ZXJtdXRsaWNoPyIsImEiOlsiWnVyIEFid2VociB2b24gSW5zZWt0ZW4i
LCJHZWdlbiBLw6RsdGUiLCJBbHMgU29ubmVuc2NodXR6IiwiWnVtIEFubG9ja2VuIHZvbiBWw7ZnZWxuIl0sImZhY3QiOiJJbiBo
w7ZoZXJlbiBNZW5nZW4gaXN0IEtvZmZlaW4gZsO8ciB2aWVsZSBJbnNla3RlbiBnaWZ0aWcuIEluIGtsZWluZW4gTWVuZ2VuIGlt
IE5la3RhciBsb2NrdCBlcyBkYWdlZ2VuIEJpZW5lbiBhbiDigJMgc2llIG1lcmtlbiBzaWNoIGRpZSBCbMO8dGVuIGJlc3Nlci4i
fSx7ImlkIjo0MjIsImNhdCI6ImVzc2VuIiwicSI6IldhcyBpc3QgZGFzIEJlc29uZGVyZSBhbSBLYWZmZWUg4oCeS29waSBMdXdh
a+KAnD8iLCJhIjpbIkRpZSBCb2huZW4gd2FyZW4gaW0gRGFybSBlaW5lciBTY2hsZWljaGthdHplIiwiRXIgd8OkY2hzdCBudXIg
YXVmIFZ1bGthbmVuIiwiRXIgd2lyZCBtaXQgU2FseiBnZXLDtnN0ZXQiLCJFciByZWlmdCBpbiBIw7ZobGVuIl0sImZhY3QiOiJF
ciBnZWjDtnJ0IHp1IGRlbiB0ZXVlcnN0ZW4gS2FmZmVlcyBkZXIgV2VsdC4gVGllcnNjaMO8dHplciBrcml0aXNpZXJlbiwgZGFz
cyB2aWVsZSBTY2hsZWljaGthdHplbiBkYWbDvHIgaW4gS8OkZmlnZW4gZ2VoYWx0ZW4gd2VyZGVuLiJ9LHsiaWQiOjQyMywiY2F0
IjoiZXNzZW4iLCJxIjoiV2llIHZpZWwgUHJvemVudCBlaW5lciBXYXNzZXJtZWxvbmUgaXN0IFdhc3Nlcj8iLCJhIjpbIsOcYmVy
IDkwICUiLCJFdHdhIDUwICUiLCJFdHdhIDcwICUiLCJFdHdhIDMwICUiXSwiZmFjdCI6IlJ1bmQgOTIgUHJvemVudCDigJMgZGFo
ZXIgZGVyIE5hbWUuIERlbiByb3RlbiBGYXJic3RvZmYgTHljb3BpbiBrZW5udCBtYW4gYXVjaCBhdXMgVG9tYXRlbi4ifSx7Imlk
Ijo0MjQsImNhdCI6ImVzc2VuIiwicSI6IldpZSB2aWVsIFByb3plbnQgZWluZXMgQXBmZWxzIGlzdCB1bmdlZsOkaHIgTHVmdD8i
LCJhIjpbIkV0d2EgMjUgJSIsIjAgJSIsIkV0d2EgNSAlIiwiRXR3YSA2MCAlIl0sImZhY3QiOiJEaWUgTHVmdCBzdGVja3Qgendp
c2NoZW4gZGVuIFplbGxlbiBkZXMgRnJ1Y2h0ZmxlaXNjaHMuIERlc2hhbGIgc2Nod2ltbWVuIMOEcGZlbCBpbSBXYXNzZXIuIn0s
eyJpZCI6NDI1LCJjYXQiOiJlc3NlbiIsInEiOiJXYXMgaXN0IGRhcyBCZXNvbmRlcmUgYW0gc2FyZGlzY2hlbiBLw6RzZSDigJ5D
YXN1IE1hcnp14oCcPyIsImEiOlsiRXIgZW50aMOkbHQgbGViZW5kZSBNYWRlbiIsIkVyIGlzdCBibGF1IGdlZsOkcmJ0IiwiRXIg
cmVpZnQgaW0gTWVlciIsIkVyIGlzdCBhdXMgRXNlbHNtaWxjaCJdLCJmYWN0IjoiTGFydmVuIGRlciBLw6RzZWZsaWVnZSB6ZXJz
ZXR6ZW4gZGFzIEZldHQsIHVuZCBkZXIgS8Okc2Ugd2lyZCB3ZWljaC4gV2VpbCBlciBnZWdlbiBIeWdpZW5ldm9yc2NocmlmdGVu
IHZlcnN0w7bDn3QsIGRhcmYgZXIgZWlnZW50bGljaCBuaWNodCB2ZXJrYXVmdCB3ZXJkZW4uIn0seyJpZCI6NDI2LCJjYXQiOiJl
c3NlbiIsInEiOiJXYXJ1bSBtdXNzIG1hbiBiZWkgQ2FzaGV3a2VybmVuIG1pdCBTY2hhbGUgYXVmcGFzc2VuPyIsImEiOlsiRGll
IFNjaGFsZSBlbnRow6RsdCBlaW4gw6R0emVuZGVzIMOWbCIsIkRpZSBTY2hhbGUgZXhwbG9kaWVydCBiZWltIEVyaGl0emVuIiwi
RGllIFNjaGFsZSBpc3QgbWFnbmV0aXNjaCIsIkRpZSBTY2hhbGUgZW50aMOkbHQgS29mZmVpbiJdLCJmYWN0IjoiRGFzIMOWbCBp
c3QgbWl0IGRlbSBHaWZ0IGRlcyBHaWZ0c3VtYWNocyB2ZXJ3YW5kdCB1bmQgcmVpenQgZGllIEhhdXQgc3RhcmsuIERhcnVtIHdl
cmRlbiBDYXNoZXdzIHZvciBkZW0gVmVya2F1ZiBlcmhpdHp0IHVuZCBnZXNjaMOkbHQuIn0seyJpZCI6NDI3LCJjYXQiOiJlc3Nl
biIsInEiOiJXYXMgaXN0IGFuIEJhbmFuZW4gbGVpY2h0IHJhZGlvYWt0aXY/IiwiYSI6WyJEYXMgbmF0w7xybGljaGUgS2FsaXVt
IiwiRGllIFNjaGFsZSBkdXJjaCBTb25uZW5saWNodCIsIkVpbiBQZmxhbnplbnNjaHV0em1pdHRlbCIsIk5pY2h0cyDigJMgZGFz
IGlzdCBlaW4gTXl0aG9zIl0sImZhY3QiOiJFaW4gd2luemlnZXIgVGVpbCBkZXMgS2FsaXVtcyBpc3QgcmFkaW9ha3RpdmVzIEth
bGl1bS00MC4gR2Vmw6RocmxpY2ggaXN0IGRhcyBuaWNodCDigJMgdW5zZXIgS8O2cnBlciBlbnRow6RsdCBzZWxic3Qgc3TDpG5k
aWcgS2FsaXVtLTQwLiJ9LHsiaWQiOjQyOCwiY2F0IjoiZXNzZW4iLCJxIjoiV2VsY2hlbiBUZWlsIGRlcyBSaGFiYXJiZXJzIHNv
bGx0ZSBtYW4gbmljaHQgZXNzZW4/IiwiYSI6WyJEaWUgQmzDpHR0ZXIiLCJEaWUgU3RpZWxlIiwiRGllIHJvdGUgSGF1dCBkZXIg
U3RpZWxlIiwiRGllIEZhc2VybiBkZXIgU3RpZWxlIl0sImZhY3QiOiJEaWUgQmzDpHR0ZXIgZW50aGFsdGVuIHZpZWwgT3hhbHPD
pHVyZS4gR2VnZXNzZW4gd2VyZGVuIGRpZSBTdGllbGUg4oCTIGJvdGFuaXNjaCBpc3QgUmhhYmFyYmVyIMO8YnJpZ2VucyBlaW4g
R2Vtw7xzZSwga2VpbiBPYnN0LiJ9LHsiaWQiOjQyOSwiY2F0IjoiZXNzZW4iLCJxIjoiV2FzIHBhc3NpZXJ0IG1pdCBUb25pYyBX
YXRlciB1bnRlciBTY2h3YXJ6bGljaHQ/IiwiYSI6WyJFcyBsZXVjaHRldCBibGF1IiwiRXMgZsOkcmJ0IHNpY2ggcm90IiwiRXMg
c3BydWRlbHQgc3TDpHJrZXIiLCJFcyB3aXJkIHRyw7xiIl0sImZhY3QiOiJEYXMgZW50aGFsdGVuZSBDaGluaW4gbGV1Y2h0ZXQg
dW50ZXIgVVYtTGljaHQuIENoaW5pbiB3dXJkZSBmcsO8aGVyIGFscyBNaXR0ZWwgZ2VnZW4gTWFsYXJpYSBlaW5nZXNldHp0LiJ9
LHsiaWQiOjQzMCwiY2F0IjoiZXNzZW4iLCJxIjoiTmFjaCB3ZW0gc29sbCBkYXMgU2FuZHdpY2ggYmVuYW5udCBzZWluPyIsImEi
OlsiTmFjaCBlaW5lbSBlbmdsaXNjaGVuIEdyYWZlbiIsIk5hY2ggZWluZW0gQsOkY2tlciBuYW1lbnMgU2FuZHkiLCJOYWNoIGRl
bSBXb3J0IOKAnlNhbmTigJwiLCJOYWNoIGVpbmVtIEthcnRlbnNwaWVsIl0sImZhY3QiOiJKb2huIE1vbnRhZ3UsIGRlciA0LiBF
YXJsIG9mIFNhbmR3aWNoLCBzb2xsIGJlbGVndGUgQnJvdGUgZ2VnZXNzZW4gaGFiZW4sIHVtIG5pY2h0IHZvbSBTcGllbC0gb2Rl
ciBTY2hyZWlidGlzY2ggYXVmc3RlaGVuIHp1IG3DvHNzZW4uIFNpY2hlciBiZWxlZ3QgaXN0IGRpZSBHZXNjaGljaHRlIG5pY2h0
LiJ9LHsiaWQiOjQzMSwiY2F0IjoiZXNzZW4iLCJxIjoiV2VsY2hlcyBHZXfDvHJ6IGlzdCBuYWNoIEdld2ljaHQgZGFzIHRldWVy
c3RlIGRlciBXZWx0PyIsImEiOlsiU2FmcmFuIiwiWmltdCIsIlBmZWZmZXIiLCJNdXNrYXQiXSwiZmFjdCI6IkbDvHIgZWluIEtp
bG8gYnJhdWNodCBtYW4gZGllIEbDpGRlbiB2b24gcnVuZCAxNTAuMDAwIEtyb2t1c2Jsw7x0ZW4g4oCTIGFsbGVzIHdpcmQgdm9u
IEhhbmQgZ2VwZmzDvGNrdC4ifSx7ImlkIjo0MzIsImNhdCI6ImVzc2VuIiwicSI6IldhcyBpc3Qg4oCeQXJhY2hpYnV0eXJvcGhv
Ymll4oCcPyIsImEiOlsiQW5nc3QsIGRhc3MgRXJkbnVzc2J1dHRlciBhbSBHYXVtZW4ga2xlYnQiLCJBbmdzdCB2b3IgU3Bpbm5l
biBpbSBFc3NlbiIsIkFuZ3N0IHZvciBCdXR0ZXIiLCJBbmdzdCB2b3IgZGVtIEtvY2hlbiJdLCJmYWN0IjoiRGFzIFdvcnQgaXN0
IGVoZXIgZWluIFNjaGVyeiBhbHMgZWluZSBlY2h0ZSBEaWFnbm9zZSDigJMgemVpZ3QgYWJlciwgZGFzcyBlcyBmw7xyIGZhc3Qg
amVkZSBBbmdzdCBlaW5lbiBGYWNoYmVncmlmZiBnaWJ0LiJ9LHsiaWQiOjQzMywiY2F0IjoiZXNzZW4iLCJxIjoiV29uYWNoIHd1
cmRlIGRpZSBLaXdpLUZydWNodCBiZW5hbm50PyIsImEiOlsiTmFjaCBkZW0gVm9nZWwgS2l3aSIsIk5hY2ggZWluZW0gT3J0IGlu
IENoaW5hIiwiTmFjaCBlaW5lbSBNYW9yaS1Iw6R1cHRsaW5nIiwiTmFjaCBkZW0gV29ydCBmw7xyIOKAnmdyw7xu4oCcIl0sImZh
Y3QiOiJVcnNwcsO8bmdsaWNoIGhpZcOfIHNpZSDigJ5DaGluZXNpc2NoZSBTdGFjaGVsYmVlcmXigJwuIEV4cG9ydGV1cmUgYXVz
IE5ldXNlZWxhbmQgYmVuYW5udGVuIHNpZSB1bSAxOTU5IG5hY2ggaWhyZW0gYnJhdW5lbiwgcGVsemlnZW4gTmF0aW9uYWx2b2dl
bC4ifSx7ImlkIjo0MzQsImNhdCI6ImVzc2VuIiwicSI6IldhcyBrYW5uIHBhc3NpZXJlbiwgd2VubiBtYW4gc2VociB2aWVsIE11
c2thdG51c3MgaXNzdD8iLCJhIjpbIlZlcmdpZnR1bmcgbWl0IEhhbGx1emluYXRpb25lbiIsIkRpZSBaw6RobmUgd2VyZGVuIGdy
w7xuIiwiRGllIEhhdXQgcmllY2h0IG5hY2ggWmltdCIsIkdhciBuaWNodHMiXSwiZmFjdCI6IkluIGdyw7bDn2VyZW4gTWVuZ2Vu
IOKAkyBldHdhIGFiIGVpbmVyIGdhbnplbiBnZXJpZWJlbmVuIE51c3Mg4oCTIGthbm4gc2llIMOcYmVsa2VpdCwgSGVyenJhc2Vu
IHVuZCBIYWxsdXppbmF0aW9uZW4gYXVzbMO2c2VuLiBadW0gV8O8cnplbiByZWljaHQgZWluZSBQcmlzZS4ifSx7ImlkIjo0MzUs
ImNhdCI6ImVzc2VuIiwicSI6IkdlaMO2cnQgaW4gZWluZSBrbGFzc2lzY2hlIHLDtm1pc2NoZSBDYXJib25hcmEgU2FobmU/Iiwi
YSI6WyJOZWluIiwiSmEsIHZpZWwiLCJKYSwgZWluIFNjaHVzcyIsIk51ciBpbSBXaW50ZXIiXSwiZmFjdCI6IktsYXNzaXNjaCBz
aW5kIEVpZ2VsYiwgR3VhbmNpYWxlIChTY2h3ZWluZWJhY2tlKSwgUGVjb3Jpbm8gdW5kIHNjaHdhcnplciBQZmVmZmVyLiBDcmVt
aWcgd2lyZCBzaWUgZHVyY2ggZGFzIEVpLiJ9LHsiaWQiOjQzNiwiY2F0IjoiZXNzZW4iLCJxIjoiV29oZXIgaGF0IGRlciBDYXBw
dWNjaW5vIHNlaW5lbiBOYW1lbj8iLCJhIjpbIlZvbiBkZW4gS3V0dGVuIGRlciBLYXB1emluZXJtw7ZuY2hlIiwiVm9uIGVpbmVt
IGl0YWxpZW5pc2NoZW4gRXJmaW5kZXIiLCJWb20gaXRhbGllbmlzY2hlbiBXb3J0IGbDvHIgU2NoYXVtIiwiVm9uIGVpbmVyIFN0
YWR0IGJlaSBSb20iXSwiZmFjdCI6IkRpZSBGYXJiZSB2b24gS2FmZmVlIG1pdCBNaWxjaCBlcmlubmVydGUgYW4gZGllIGJyYXVu
ZW4gT3JkZW5zZ2V3w6RuZGVyIGRlciBLYXB1emluZXIuIn0seyJpZCI6NDM3LCJjYXQiOiJlc3NlbiIsInEiOiJXaWUgdmllbCBX
YXNzZXIgc3RlY2t0IGxhdXQgU2Now6R0enVuZ2VuIOKAnnZpcnR1ZWxs4oCcIGluIGVpbmVyIFRhc3NlIEthZmZlZSDigJMgdm9t
IEFuYmF1IGJpcyB6dXIgVGFzc2U/IiwiYSI6WyLDnGJlciAxMDAgTGl0ZXIiLCJFdHdhIDAsMiBMaXRlciIsIkV0d2EgMiBMaXRl
ciIsIkV0d2EgMTAgTGl0ZXIiXSwiZmFjdCI6IlNjaMOkdHp1bmdlbiBsaWVnZW4gYmVpIHJ1bmQgMTMwIGJpcyAxNDAgTGl0ZXJu
IHBybyBUYXNzZS4gRmFzdCBhbGxlcyBkYXZvbiBicmF1Y2h0IGRlciBBbmJhdSBkZXIgS2FmZmVlcGZsYW56ZW4uIn0seyJpZCI6
NDM4LCJjYXQiOiJlc3NlbiIsInEiOiJXYXJ1bSB0csOkbmVuIGRpZSBBdWdlbiBiZWltIFp3aWViZWxzY2huZWlkZW4/IiwiYSI6
WyJFaW4gc2Nod2VmbGlnZXMgR2FzIHJlaXp0IGRpZSBBdWdlbiIsIkRlciBTYWZ0IHNwcml0enQgaW5zIEF1Z2UiLCJad2llYmVs
biBtYWNoZW4gdHJhdXJpZyIsIkRpZSBTY2jDpHJmZSBzdGVpZ3QgaW4gZGllIE5hc2UiXSwiZmFjdCI6IkJlaW0gU2NobmVpZGVu
IGVudHN0ZWh0IGVpbiBSZWl6Z2FzLCBkYXMgZGllIE5lcnZlbiBpbSBBdWdlIHJlaXp0IOKAkyBkaWUgVHLDpG5lbiBzcMO8bGVu
IGVzIHdlZy4gR2Vrw7xobHRlIFp3aWViZWxuIHVuZCBzY2hhcmZlIE1lc3NlciBoZWxmZW4uIn0seyJpZCI6NDM5LCJjYXQiOiJl
c3NlbiIsInEiOiJXYXMgZ2xhdWJ0ZW4gdmllbGUgRXVyb3DDpGVyIGxhbmdlIMO8YmVyIGRpZSBUb21hdGU/IiwiYSI6WyJEYXNz
IHNpZSBnaWZ0aWcgaXN0IiwiRGFzcyBzaWUgdW5zdGVyYmxpY2ggbWFjaHQiLCJEYXNzIG51ciBUaWVyZSBzaWUgdmVydHJhZ2Vu
IiwiRGFzcyBtYW4gc2llIG5pY2h0IGtvY2hlbiBkYXJmIl0sImZhY3QiOiJTaWUgZ2Vow7ZydCB6dSBkZW4gTmFjaHRzY2hhdHRl
bmdld8OkY2hzZW4gd2llIGRpZSBnaWZ0aWdlIFRvbGxraXJzY2hlIOKAkyB1bmQgaWhyZSBCbMOkdHRlciBlbnRoYWx0ZW4gdGF0
c8OkY2hsaWNoIEdpZnRzdG9mZmUuIERpZSByZWlmZW4gRnLDvGNodGUgc2luZCBhYmVyIGhhcm1sb3MuIn0seyJpZCI6NTAxLCJj
YXQiOiJrdXJpb3MiLCJxIjoiV2llIGxhbmdlIGhhdHRlIGRlciBBbWVyaWthbmVyIENoYXJsZXMgT3Nib3JuZSB1bnVudGVyYnJv
Y2hlbiBTY2hsdWNrYXVmPyIsImEiOlsiNjggSmFocmUiLCI2OCBUYWdlIiwiNiBNb25hdGUiLCI4IEphaHJlIl0sImZhY3QiOiJW
b24gMTkyMiBiaXMgMTk5MCDigJMgZ2VzY2jDpHR6dCBydW5kIDQzMCBNaWxsaW9uZW4gSGlja3Nlci4gVHJvdHpkZW0gaGVpcmF0
ZXRlIGVyIHp3ZWltYWwgdW5kIGJla2FtIGFjaHQgS2luZGVyLiJ9LHsiaWQiOjUwMiwiY2F0Ijoia3VyaW9zIiwicSI6IldpZSBn
cm/DnyB3YXIgUm9iZXJ0IFdhZGxvdywgZGVyIGdyw7bDn3RlIE1lbnNjaCBkZXIgR2VzY2hpY2h0ZT8iLCJhIjpbIjIsNzIgbSIs
IjIsMzIgbSIsIjIsNTEgbSIsIjMsMDUgbSJdLCJmYWN0IjoiV2VnZW4gZWluZXIgU3TDtnJ1bmcgZGVyIEhpcm5hbmhhbmdkcsO8
c2Ugd3VjaHMgZGVyIEFtZXJpa2FuZXIgaW1tZXIgd2VpdGVyLiBFciBzdGFyYiAxOTQwIG1pdCBudXIgMjIgSmFocmVuLiJ9LHsi
aWQiOjUwMywiY2F0Ijoia3VyaW9zIiwicSI6Ikthbm4gbWFuIGRpZSBDaGluZXNpc2NoZSBNYXVlciBtaXQgYmxvw59lbSBBdWdl
IGF1cyBkZW0gQWxsIHNlaGVuPyIsImEiOlsiUHJha3Rpc2NoIG5pY2h0IOKAkyBzaWUgaXN0IHp1IHNjaG1hbCIsIkphLCBzb2dh
ciB2b20gTW9uZCIsIkphLCBhYmVyIG51ciBuYWNodHMiLCJKYSwgYXVzIGplZGVyIEjDtmhlIl0sImZhY3QiOiJTaWUgaXN0IHp3
YXIgc2VociBsYW5nLCBhYmVyIG51ciB3ZW5pZ2UgTWV0ZXIgYnJlaXQuIENoaW5hcyBlcnN0ZXIgUmF1bWZhaHJlciBZYW5nIExp
d2VpIHNhZ3RlIDIwMDMsIGVyIGhhYmUgc2llIG5pY2h0IGdlc2VoZW4uIn0seyJpZCI6NTA0LCJjYXQiOiJrdXJpb3MiLCJxIjoi
V2llIGxhbmdlIGRhdWVydGUgZGVyIGvDvHJ6ZXN0ZSBLcmllZyBkZXIgR2VzY2hpY2h0ZSAoMTg5NiwgR3Jvw59icml0YW5uaWVu
IGdlZ2VuIFNhbnNpYmFyKT8iLCJhIjpbIlVudGVyIGVpbmVyIFN0dW5kZSIsIkVpbmVuIFRhZyIsIkRyZWkgVGFnZSIsIkVpbmUg
V29jaGUiXSwiZmFjdCI6IkplIG5hY2ggUXVlbGxlIGRhdWVydGUgZGVyIEFuZ2xvLVNhbnNpYmFyaXNjaGUgS3JpZWcgbnVyIDM4
IGJpcyA0NSBNaW51dGVuLiJ9LHsiaWQiOjUwNSwiY2F0Ijoia3VyaW9zIiwicSI6IldpZSBncm/DnyB3YXIgTmFwb2xlb24gd2ly
a2xpY2g/IiwiYSI6WyJFdHdhIDEsNjkgbSwgZWhlciBkdXJjaHNjaG5pdHRsaWNoIiwiRXR3YSAxLDUwIG0iLCJFdHdhIDEsNTcg
bSIsIkV0d2EgMSw4NSBtIl0sImZhY3QiOiJEZXIgTXl0aG9zIHZvbSBrbGVpbmVuIE5hcG9sZW9uIGVudHN0YW5kIHVudGVyIGFu
ZGVyZW0gZHVyY2ggZGllIFZlcndlY2hzbHVuZyBmcmFuesO2c2lzY2hlciB1bmQgZW5nbGlzY2hlciBNYcOfZWluaGVpdGVuIOKA
kyB1bmQgZHVyY2ggYnJpdGlzY2hlIFNwb3R0YmlsZGVyLiJ9LHsiaWQiOjUwNiwiY2F0Ijoia3VyaW9zIiwicSI6IldvZHVyY2gg
d3VyZGUgZGFzIEJpbGQgZGVyIFdpa2luZ2VyIG1pdCBIw7ZybmVyaGVsbWVuIGJlcsO8aG10PyIsImEiOlsiRHVyY2ggT3Blcm4t
S29zdMO8bWUgKFdhZ25lciwgMTg3NikiLCJEdXJjaCBIZWxtZnVuZGUgaW4gV2lraW5nZXJncsOkYmVybiIsIkR1cmNoIEJlcmlj
aHRlIHLDtm1pc2NoZXIgU29sZGF0ZW4iLCJEdXJjaCBXaWtpbmdlci1XYW5kbWFsZXJlaWVuIl0sImZhY3QiOiJFY2h0ZSBXaWtp
bmdlciB0cnVnZW4gbmFjaCBhbGxlbSwgd2FzIG1hbiB3ZWnDnywga2VpbmUgSMO2cm5lcmhlbG1lLiBCZXLDvGhtdCBtYWNodGVu
IHNpZSBkaWUgS29zdMO8bWUgenUgV2FnbmVycyDigJ5SaW5nIGRlcyBOaWJlbHVuZ2Vu4oCcICgxODc2KS4ifSx7ImlkIjo1MDcs
ImNhdCI6Imt1cmlvcyIsInEiOiJTdGltbXQgZXMsIGRhc3MgQWxiZXJ0IEVpbnN0ZWluIGluIE1hdGhlIGR1cmNoZ2VmYWxsZW4g
aXN0PyIsImEiOlsiTmVpbiwgZXIgd2FyIHNlaHIgZ3V0IGluIE1hdGhlIiwiSmEsIGluIGRlciBHcnVuZHNjaHVsZSIsIkphLCBp
bSBBYml0dXIiLCJKYSwgYW4gZGVyIFVuaSJdLCJmYWN0IjoiQWxzIGVyIDE5MzUgdm9uIGRlbSBHZXLDvGNodCBow7ZydGUsIHNh
Z3RlIGVyOiBFciBzZWkgbmllIGluIE1hdGhlIGR1cmNoZ2VmYWxsZW4g4oCTIHNjaG9uIHZvciAxNSBoYWJlIGVyIERpZmZlcmVu
dGlhbC0gdW5kIEludGVncmFscmVjaG51bmcgYmVoZXJyc2NodC4ifSx7ImlkIjo1MDgsImNhdCI6Imt1cmlvcyIsInEiOiJTZWl0
IHdhbm4gbGV1Y2h0ZXQgZGllIOKAnkNlbnRlbm5pYWwgTGlnaHTigJwsIGRpZSB3b2hsIGxhbmdsZWJpZ3N0ZSBHbMO8aGJpcm5l
IGRlciBXZWx0PyIsImEiOlsiU2VpdCAxOTAxIiwiU2VpdCAxOTUwIiwiU2VpdCAxOTg1IiwiU2VpdCAxODc1Il0sImZhY3QiOiJT
aWUgaMOkbmd0IGluIGVpbmVyIEZldWVyd2FjaGUgaW4gTGl2ZXJtb3JlIChLYWxpZm9ybmllbikgdW5kIGJyZW5udCBmYXN0IHVu
dW50ZXJicm9jaGVuIOKAkyBlaW5lIFdlYmNhbSDDvGJlcnRyw6RndCBzaWUgbGl2ZS4ifSx7ImlkIjo1MDksImNhdCI6Imt1cmlv
cyIsInEiOiJXYXMgaXN0IMOkbHRlcjogZGllIFVuaXZlcnNpdMOkdCBPeGZvcmQgb2RlciBkYXMgQXp0ZWtlbnJlaWNoPyIsImEi
OlsiRGllIFVuaXZlcnNpdMOkdCBPeGZvcmQiLCJEYXMgQXp0ZWtlbnJlaWNoIiwiQmVpZGUgZ2xlaWNoIGFsdCIsIkRhcyBsw6Rz
c3Qgc2ljaCBuaWNodCBzYWdlbiJdLCJmYWN0IjoiSW4gT3hmb3JkIHd1cmRlIHNjaG9uIHVtIDEwOTYgZ2VsZWhydC4gRGllIEF6
dGVrZW4gZ3LDvG5kZXRlbiBpaHJlIEhhdXB0c3RhZHQgVGVub2NodGl0bMOhbiBlcnN0IDEzMjUuIn0seyJpZCI6NTEwLCJjYXQi
OiJrdXJpb3MiLCJxIjoiV2VtIGxlYnRlIEtsZW9wYXRyYSB6ZWl0bGljaCBuw6RoZXI6IGRlbSBCYXUgZGVyIENoZW9wcy1QeXJh
bWlkZSBvZGVyIGRlciBNb25kbGFuZHVuZz8iLCJhIjpbIkRlciBNb25kbGFuZHVuZyIsIkRlbSBCYXUgZGVyIFB5cmFtaWRlIiwi
QmVpZGVtIGdsZWljaCBuYWgiLCJTaWUgbGVidGUgdm9yIGJlaWRlbSJdLCJmYWN0IjoiRGllIFB5cmFtaWRlIHdhciB6dSBpaHJl
ciBaZWl0IHNjaG9uIHJ1bmQgMi41MDAgSmFocmUgYWx0LiBWb24gS2xlb3BhdHJhcyBUb2QgKDMwIHYuIENoci4pIGJpcyB6dXIg
TW9uZGxhbmR1bmcgMTk2OSBzaW5kIGVzIGtuYXBwIDIuMDAwIEphaHJlLiJ9LHsiaWQiOjUxMSwiY2F0Ijoia3VyaW9zIiwicSI6
IkdhYiBlcyBub2NoIE1hbW11dHMsIGFscyBkaWUgUHlyYW1pZGVuIHZvbiBHaXplaCBnZWJhdXQgd3VyZGVuPyIsImEiOlsiSmEs
IGF1ZiBlaW5lciBJbnNlbCBpbSBOb3JkcG9sYXJtZWVyIiwiTmVpbiwgZGllIHN0YXJiZW4gdmllbCBmcsO8aGVyIGF1cyIsIkph
LCBzb2dhciBpbiDDhGd5cHRlbiIsIk1hbW11dHMgZ2FiIGVzIG5pZSJdLCJmYWN0IjoiQXVmIGRlciBXcmFuZ2VsLUluc2VsIHZv
ciBTaWJpcmllbiBsZWJ0ZW4gV29sbGhhYXJtYW1tdXRzIG5vY2ggYmlzIHZvciBldHdhIDQuMDAwIEphaHJlbi4ifSx7ImlkIjo1
MTIsImNhdCI6Imt1cmlvcyIsInEiOiJXb21pdCBiZWdhbm4gZGllIEZpcm1hIE5pbnRlbmRvIGltIEphaHIgMTg4OT8iLCJhIjpb
Ik1pdCBTcGllbGthcnRlbiIsIk1pdCBTcGllbHpldWdhdXRvcyIsIk1pdCBSYWRpb3MiLCJNaXQgVGF4aXMiXSwiZmFjdCI6Ilp1
ZXJzdCBtYWNodGUgTmludGVuZG8gaGFuZGJlbWFsdGUgSGFuYWZ1ZGEtS2FydGVuLiBJbiBkZW4gMTk2MGVybiB2ZXJzdWNodGUg
ZXMgZGllIEZpcm1hIHNvZ2FyIG1pdCBUYXhpcyB1bmQgSW5zdGFudC1SZWlzLiJ9LHsiaWQiOjUxMywiY2F0Ijoia3VyaW9zIiwi
cSI6IldvaGVyIGtvbW10IGRlciBOYW1lIExFR08/IiwiYSI6WyJEw6RuaXNjaCDigJ5sZWcgZ29kdOKAnCDigJMgc3BpZWwgZ3V0
IiwiTGF0ZWluaXNjaCDigJ5sZWdv4oCcIOKAkyBpY2ggbGVzZSIsIlZvbSBHcsO8bmRlciBNci4gTGVnbyIsIlZvbSBXb3J0IOKA
nmxlZ2Vu4oCcIl0sImZhY3QiOiJEaWUgZMOkbmlzY2hlIEZpcm1hIHN0ZWxsdGUgYW5mYW5ncyBIb2x6c3BpZWx6ZXVnIGhlci4g
RGFzcyDigJ5sZWdv4oCcIGF1ZiBMYXRlaW5pc2NoIOKAnmljaCBsZXNl4oCcIG9kZXIg4oCeaWNoIHNhbW1sZeKAnCBiZWRldXRl
dCwgaXN0IHJlaW5lciBadWZhbGwuIn0seyJpZCI6NTE0LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2llIHZpZWwgR2VsZCBib3QgQmll
bGVmZWxkIDIwMTkgZsO8ciBkZW4gQmV3ZWlzLCBkYXNzIGVzIGRpZSBTdGFkdCBuaWNodCBnaWJ0PyIsImEiOlsiMSBNaWxsaW9u
IEV1cm8iLCIxLjAwMCBFdXJvIiwiMTAwIEV1cm8iLCIxIEV1cm8iXSwiZmFjdCI6IkRpZSDigJ5CaWVsZWZlbGQtVmVyc2Nod8O2
cnVuZ+KAnCBpc3QgZWluIEludGVybmV0LVdpdHogdm9uIDE5OTQuIERlbiBCZXdlaXMga29ubnRlIG5hdMO8cmxpY2ggbmllbWFu
ZCBsaWVmZXJuLiJ9LHsiaWQiOjUxNSwiY2F0Ijoia3VyaW9zIiwicSI6IldhcyBkYXVlcnQgYXVmIGRlciBWZW51cyBsw6RuZ2Vy
OiBlaW5lIERyZWh1bmcgdW0gc2ljaCBzZWxic3Qgb2RlciBlaW5lIFJ1bmRlIHVtIGRpZSBTb25uZT8iLCJhIjpbIkRpZSBEcmVo
dW5nIHVtIHNpY2ggc2VsYnN0IiwiRGllIFJ1bmRlIHVtIGRpZSBTb25uZSIsIkJlaWRlcyBnbGVpY2ggbGFuZyIsIkRpZSBWZW51
cyBkcmVodCBzaWNoIG5pY2h0Il0sImZhY3QiOiJGw7xyIGVpbmUgRHJlaHVuZyBicmF1Y2h0IHNpZSBydW5kIDI0MyBFcmR0YWdl
LCBmw7xyIGVpbmUgUnVuZGUgdW0gZGllIFNvbm5lIG51ciBydW5kIDIyNS4gQXXDn2VyZGVtIGRyZWh0IHNpZSBzaWNoIGFuZGVy
c2hlcnVtIGFscyBkaWUgRXJkZS4ifSx7ImlkIjo1MTYsImNhdCI6Imt1cmlvcyIsInEiOiJXYXMgemVpZ3RlIGRpZSBlcnN0ZSBX
ZWJjYW0gZGVyIFdlbHQgKDE5OTEsIFVuaSBDYW1icmlkZ2UpPyIsImEiOlsiRWluZSBLYWZmZWVtYXNjaGluZSIsIkVpbiBBcXVh
cml1bSIsIkVpbmVuIFBhcmtwbGF0eiIsIkVpbmVuIEhhbXN0ZXJrw6RmaWciXSwiZmFjdCI6IkRpZSBGb3JzY2hlciB3b2xsdGVu
IHNlaGVuLCBvYiBub2NoIEthZmZlZSBkYSBpc3QsIGJldm9yIHNpZSBkZW4gV2VnIHp1ciBLYW5uZSBtYWNodGVuLiBBYiAxOTkz
IHdhciBkYXMgQmlsZCBpbSBJbnRlcm5ldCB6dSBzZWhlbi4ifSx7ImlkIjo1MTcsImNhdCI6Imt1cmlvcyIsInEiOiJXaWUgZW50
c3RhbmQgZGVyIFBvc3QtaXQtWmV0dGVsPyIsImEiOlsiQXVzIGVpbmVtIG1pc3NnbMO8Y2t0ZW4gU3VwZXJrbGViZXIiLCJBdXMg
ZWluZXIgQnJpZWZtYXJrZW4tSWRlZSIsIkF1cyBUYXBldGVucmVzdGVuIiwiQXVzIGVpbmVtIEtpbmRlcnNwaWVsemV1ZyJdLCJm
YWN0IjoiU3BlbmNlciBTaWx2ZXIgZW50d2lja2VsdGUgMTk2OCBlaW5lbiBLbGViZXIsIGRlciBrYXVtIGtsZWJ0ZS4gU2VpbiBL
b2xsZWdlIEFydCBGcnkgbnV0enRlIGlobiBzcMOkdGVyIGbDvHIgTGVzZXplaWNoZW4gaW4gc2VpbmVtIEdlc2FuZ2J1Y2guIn0s
eyJpZCI6NTE4LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2FzIGJyYWNodGUgZGVuIEVyZmluZGVyIGRlciBNaWtyb3dlbGxlIGF1ZiBk
aWUgSWRlZT8iLCJhIjpbIkVpbiBnZXNjaG1vbHplbmVyIFNjaG9rb3JpZWdlbCIsIkVpbiBrb2NoZW5kZXIgVGVla2Vzc2VsIiwi
RWluIGFuZ2VicmFubnRlcyBCcm90IiwiRWluIHdhcm1lciBLYWZmZWUiXSwiZmFjdCI6IlBlcmN5IFNwZW5jZXIgYXJiZWl0ZXRl
IDE5NDUgYW4gUmFkYXJnZXLDpHRlbiwgYWxzIGluIHNlaW5lciBUYXNjaGUgZWluIFNjaG9rb3JpZWdlbCBzY2htb2x6LiBBbHMg
TsOkY2hzdGVzIHByb2JpZXJ0ZSBlciBlcyBtaXQgUG9wY29ybi4ifSx7ImlkIjo1MTksImNhdCI6Imt1cmlvcyIsInEiOiJXYXMg
aXN0IGRhcyBHcsO2w590ZSwgZGFzIGRlciBGcmFuem9zZSBNaWNoZWwgTG90aXRvICjigJ5Nb25zaWV1ciBNYW5nZXRvdXTigJwp
IGF1ZmdlZ2Vzc2VuIGhhdD8iLCJhIjpbIkVpbiBGbHVnemV1ZyIsIkVpbiBGYWhycmFkIiwiRWluIEZlcm5zZWhlciIsIkVpbiBF
aW5rYXVmc3dhZ2VuIl0sImZhY3QiOiJFciB6ZXJsZWd0ZSBlaW5lIENlc3NuYSAxNTAgdW5kIGHDnyBzaWUgdm9uIDE5NzggYmlz
IDE5ODAgU3TDvGNrIGbDvHIgU3TDvGNrIGF1Zi4ifSx7ImlkIjo1MjAsImNhdCI6Imt1cmlvcyIsInEiOiJXaWUgbGFuZ2UgYmxp
ZWIgZGVyIFNjaMO8bGVyIFJhbmR5IEdhcmRuZXIgMTk2NCBmw7xyIGVpbiBFeHBlcmltZW50IHdhY2g/IiwiYSI6WyJHdXQgMTEg
VGFnZSIsIjM2IFN0dW5kZW4iLCIzIFRhZ2UiLCIxIE1vbmF0Il0sImZhY3QiOiJFcyB3YXJlbiAyNjQgU3R1bmRlbi4gRGFuYWNo
IHNjaGxpZWYgZXIga25hcHAgMTUgU3R1bmRlbi4gR3Vpbm5lc3MgbmltbXQgc29sY2hlIFJla29yZGUgaGV1dGUgd2VnZW4gZGVy
IEdlc3VuZGhlaXRzZ2VmYWhyIG5pY2h0IG1laHIgYW4uIn0seyJpZCI6NTIxLCJjYXQiOiJrdXJpb3MiLCJxIjoiV2FydW0gYmVu
YW5udGUgc2ljaCBkYXMgw7ZzdGVycmVpY2hpc2NoZSBEb3JmIEZ1Y2tpbmcgMjAyMSB1bT8iLCJhIjpbIldlZ2VuIHN0w6RuZGln
IGdla2xhdXRlciBPcnRzc2NoaWxkZXIiLCJXZWdlbiBlaW5lciB2ZXJsb3JlbmVuIFdldHRlIiwiV2VnZW4gZWluZXMgRmlsbXMi
LCJXZWdlbiBlaW5lciBHZW1laW5kZWZ1c2lvbiJdLCJmYWN0IjoiVG91cmlzdGVuIGZvdG9ncmFmaWVydGVuIHNpY2ggdm9yIGRl
biBTY2hpbGRlcm4gdW5kIG5haG1lbiBzaWUgb2Z0IG1pdC4gU2VpdCAyMDIxIGhlacOfdCBkZXIgT3J0IEZ1Z2dpbmcuIn0seyJp
ZCI6NTIyLCJjYXQiOiJrdXJpb3MiLCJxIjoiV2llIHZpZWxlIEJyw7xja2VuIGhhdCBIYW1idXJnIHVuZ2Vmw6Rocj8iLCJhIjpb
IlJ1bmQgMi41MDAiLCJSdW5kIDI1MCIsIlJ1bmQgMjUiLCJSdW5kIDI1LjAwMCJdLCJmYWN0IjoiRGFzIHNpbmQgbWVociBhbHMg
VmVuZWRpZyB1bmQgQW1zdGVyZGFtIHp1c2FtbWVuLiBEYW1pdCBnaWx0IEhhbWJ1cmcgYWxzIGJyw7xja2VucmVpY2hzdGUgU3Rh
ZHQgRXVyb3Bhcy4ifSx7ImlkIjo1MjMsImNhdCI6Imt1cmlvcyIsInEiOiJXaWUgaGVpw58ga2FubiBlaW4gQmxpdHogd2VyZGVu
PyIsImEiOlsiUnVuZCAzMC4wMDAgwrBDIiwiUnVuZCAzMDAgwrBDIiwiUnVuZCAzLjAwMCDCsEMiLCJSdW5kIDMgTWlsbGlvbmVu
IMKwQyJdLCJmYWN0IjoiRGFzIGlzdCBldHdhIGbDvG5mbWFsIHNvIGhlacOfIHdpZSBkaWUgT2JlcmZsw6RjaGUgZGVyIFNvbm5l
LiJ9LHsiaWQiOjUyNCwiY2F0Ijoia3VyaW9zIiwicSI6IldhcyBwYXNzaWVydCBtaXQgQXN0cm9uYXV0ZW4gbmFjaCBsw6RuZ2Vy
ZXIgWmVpdCBpbSBBbGw/IiwiYSI6WyJTaWUgd2VyZGVuIGVpbiBwYWFyIFplbnRpbWV0ZXIgZ3LDtsOfZXIiLCJTaWUgd2VyZGVu
IGtsZWluZXIiLCJJaHJlIEhhYXJlIGjDtnJlbiBhdWYgenUgd2FjaHNlbiIsIklocmUgQXVnZW5mYXJiZSDDpG5kZXJ0IHNpY2gi
XSwiZmFjdCI6Ik9obmUgU2Nod2Vya3JhZnQgZGVobnQgc2ljaCBkaWUgV2lyYmVsc8OkdWxlIOKAkyBiaXMgenUgcnVuZCAzIFBy
b3plbnQgZGVyIEvDtnJwZXJncsO2w59lLiBadXLDvGNrIGF1ZiBkZXIgRXJkZSBzY2hydW1wZmVuIHNpZSB3aWVkZXIuIn0seyJp
ZCI6NTI1LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2llIGxhbmdlIGRhdWVydGUgaW0gTWl0dGVsYWx0ZXIgZWluIOKAnk1vbWVudOKA
nCBhbHMgWmVpdGVpbmhlaXQ/IiwiYSI6WyI5MCBTZWt1bmRlbiIsIjEgU2VrdW5kZSIsIjEgU3R1bmRlIiwiMSBUYWciXSwiZmFj
dCI6IkVpbmUgU3R1bmRlIGhhdHRlIDQwIE1vbWVudGUuIEJlc2NocmllYmVuIGhhdCBkYXMgZGVyIEdlbGVocnRlIEJlZGEgc2No
b24gaW0gOC4gSmFocmh1bmRlcnQuIn0seyJpZCI6NTI2LCJjYXQiOiJrdXJpb3MiLCJxIjoiQXVzIHdlbGNoZXIgU3ByYWNoZSBz
dGFtbXQgZGFzIFdvcnQg4oCeUm9ib3RlcuKAnD8iLCJhIjpbIkF1cyBkZW0gVHNjaGVjaGlzY2hlbiIsIkF1cyBkZW0gSmFwYW5p
c2NoZW4iLCJBdXMgZGVtIEVuZ2xpc2NoZW4iLCJBdXMgZGVtIEdyaWVjaGlzY2hlbiJdLCJmYWN0IjoiS2FyZWwgxIxhcGVrIGJl
bnV0enRlIGVzIDE5MjAgaW4gc2VpbmVtIFRoZWF0ZXJzdMO8Y2sg4oCeUi5VLlIu4oCcIOKAkyBlcmZ1bmRlbiBoYXQgZXMgc2Vp
biBCcnVkZXIgSm9zZWYuIOKAnlJvYm90YeKAnCBiZWRldXRldCBGcm9uLSBvZGVyIFp3YW5nc2FyYmVpdC4ifSx7ImlkIjo1Mjcs
ImNhdCI6Imt1cmlvcyIsInEiOiJXYXMgd2FyIGRhcyDigJ5CbHV04oCcIGluIGRlciBiZXLDvGhtdGVuIER1c2Noc3plbmUgdm9u
IEhpdGNoY29ja3Mg4oCeUHN5Y2hv4oCcICgxOTYwKT8iLCJhIjpbIlNjaG9rb2xhZGVuc2lydXAiLCJLZXRjaHVwIiwiUm90ZSBU
aW50ZSIsIlNjaHdlaW5lYmx1dCJdLCJmYWN0IjoiRGVyIEZpbG0gaXN0IHNjaHdhcnotd2Vpw58g4oCTIGRhIHNhaCBkdW5rbGVy
IFNjaG9rb3NpcnVwIGVjaHRlciBhdXMgYWxzIHJvdGUgVGhlYXRlcmZhcmJlLiJ9LHsiaWQiOjUyOCwiY2F0Ijoia3VyaW9zIiwi
cSI6IldlbGNoZSBCZWhhbmRsdW5nIGdlZ2VuIERhdWVyLVNjaGx1Y2thdWYgYnJhY2h0ZSAyMDA2IGRlbiBJZy1Ob2JlbHByZWlz
IGbDvHIgTWVkaXppbj8iLCJhIjpbIkVpbmUgTWFzc2FnZSBpbSBFbmRkYXJtIiwiRWluIEtvcGZzdGFuZCBtaXQgWml0cm9uZSIs
IkVpbiBncm/Dn2VyIFNjaHJlY2siLCJFaW4gTMO2ZmZlbCBTZW5mIl0sImZhY3QiOiLDhHJ6dGUgaGF0dGVuIGJlcmljaHRldCwg
ZGFzcyBlaW5lIEZpbmdlcm1hc3NhZ2UgaW0gUG8gUGF0aWVudGVuIHZvbSBoYXJ0bsOkY2tpZ2VuIFNjaGx1Y2thdWYgYmVmcmVp
dGUuIERlciBJZy1Ob2JlbHByZWlzIGVocnQgRm9yc2NodW5nLCBkaWUgZXJzdCB6dW0gTGFjaGVuIHVuZCBkYW5uIHp1bSBOYWNo
ZGVua2VuIGJyaW5ndC4ifSx7ImlkIjo1MjksImNhdCI6Imt1cmlvcyIsInEiOiJXbyB0dXQgZWluIEJpZW5lbnN0aWNoIGxhdXQg
ZWluZW0gU2VsYnN0dmVyc3VjaCAoSWctTm9iZWxwcmVpcyAyMDE1KSBhbSBtZWlzdGVuIHdlaD8iLCJhIjpbIkltIE5hc2VubG9j
aCIsIkFtIFBlbmlzIiwiQW4gZGVyIEZ1w59zb2hsZSIsIkF1ZiBkZXIgS29wZmhhdXQiXSwiZmFjdCI6IkRlciBGb3JzY2hlciBs
aWXDnyBzaWNoIGFuIDI1IEvDtnJwZXJzdGVsbGVuIHN0ZWNoZW4uIFBsYXR6IDE6IE5hc2VubG9jaCwgUGxhdHogMjogT2Jlcmxp
cHBlLCBQbGF0eiAzOiBQZW5pcy4gQW0gd2VuaWdzdGVuIHdlaCB0YXQgZXMgYW0gU2Now6RkZWwuIn0seyJpZCI6NTMwLCJjYXQi
OiJrdXJpb3MiLCJxIjoiV2VsY2hlciBQaW5ndWluIHd1cmRlIHZvbiBkZXIgbm9yd2VnaXNjaGVuIEvDtm5pZ3NnYXJkZSB6dW0g
Uml0dGVyIGdlc2NobGFnZW4/IiwiYSI6WyJTaXIgTmlscyBPbGF2IiwiU2lyIFBpbmd1IiwiU2lyIFR1eCIsIlNpciBIYXBweSBG
ZWV0Il0sImZhY3QiOiJEZXIgS8O2bmlnc3Bpbmd1aW4gbGVidCBpbSBab28gdm9uIEVkaW5idXJnaCB1bmQgaXN0IE1hc2tvdHRj
aGVuIGRlciBHYXJkZS4gUml0dGVyIGlzdCBlciBzZWl0IDIwMDgg4oCTIHVuZCBzZWl0IDIwMjMgc29nYXIgR2VuZXJhbG1ham9y
LiJ9LHsiaWQiOjUzMSwiY2F0Ijoia3VyaW9zIiwicSI6IldvZsO8ciBnYWIgZXMgMjAyMCBlaW5lbiBJZy1Ob2JlbHByZWlzIGlu
IEFrdXN0aWs/IiwiYSI6WyJFaW4gQWxsaWdhdG9yIGF0bWV0ZSBIZWxpdW0gZWluIiwiRWluIEh1bmQgc2FuZyBPcGVybmFyaWVu
IiwiRWluIFBhcGFnZWkgbGVybnRlIHJhcHBlbiIsIkVpbiBXYWwgcGZpZmYgTW96YXJ0Il0sImZhY3QiOiJNaXQgSGVsaXVtIGts
YW5nZW4gc2VpbmUgUnVmZSBhbmRlcnMuIERhcyB6ZWlndGU6IERpZSBSdWZlIGhhbGxlbiBpbSBLw7ZycGVyIHdpZGVyIOKAkyB1
bmQga8O2bm5lbiBzbyBldHdhcyDDvGJlciBkaWUgR3LDtsOfZSBkZXMgVGllcnMgdmVycmF0ZW4uIn0seyJpZCI6NTMyLCJjYXQi
OiJrdXJpb3MiLCJxIjoiV2VsY2hlcyBMYW5kIGhhdCDigJMgbWl0IGFsbGVuIMOcYmVyc2VlZ2ViaWV0ZW4g4oCTIGRpZSBtZWlz
dGVuIFplaXR6b25lbj8iLCJhIjpbIkZyYW5rcmVpY2giLCJSdXNzbGFuZCIsIlVTQSIsIkNoaW5hIl0sImZhY3QiOiJEYW5rIEdl
YmlldGVuIHZvbiBkZXIgS2FyaWJpayBiaXMgaW4gZGVuIFBhemlmaWsga29tbXQgRnJhbmtyZWljaCBhdWYgMTIgWmVpdHpvbmVu
LiBEYXMgcmllc2lnZSBDaGluYSBoYXQgZGFnZWdlbiBudXIgZWluZS4ifSx7ImlkIjo1MzMsImNhdCI6Imt1cmlvcyIsInEiOiJX
YXMgaXN0IGRhcyBOYXRpb25hbHRpZXIgdm9uIFNjaG90dGxhbmQ/IiwiYSI6WyJEYXMgRWluaG9ybiIsIkRlciBSb3RoaXJzY2gi
LCJEYXMgSG9jaGxhbmRyaW5kIiwiRGFzIFNjaGFmIl0sImZhY3QiOiJEYXMgRmFiZWx3ZXNlbiBzdGVodCBmw7xyIFJlaW5oZWl0
IHVuZCBTdMOkcmtlIHVuZCBpc3Qgc2VpdCBKYWhyaHVuZGVydGVuIGltIHNjaG90dGlzY2hlbiBXYXBwZW4genUgZmluZGVuLiJ9
LHsiaWQiOjUzNCwiY2F0Ijoia3VyaW9zIiwicSI6IldpZSBsYW5nZSBsZWJ0ZSBkYXMgSHVobiDigJ5NaWtl4oCcIGluIGRlbiBV
U0Egb2huZSBLb3BmPyIsImEiOlsiRXR3YSAxOCBNb25hdGUiLCJFdHdhIDE4IE1pbnV0ZW4iLCJFdHdhIDE4IFN0dW5kZW4iLCJF
dHdhIDE4IFRhZ2UiXSwiZmFjdCI6IkJlaW0gU2NobGFjaHRlbiAxOTQ1IGJsaWViIGVpbiBUZWlsIGRlcyBIaXJuc3RhbW1zIGVy
aGFsdGVuLiBNaWtlIHd1cmRlIG1pdCBlaW5lciBQaXBldHRlIGdlZsO8dHRlcnQgdW5kIGFscyBBdHRyYWt0aW9uIGR1cmNocyBM
YW5kIGdlZmFocmVuLiJ9LHsiaWQiOjUzNSwiY2F0Ijoia3VyaW9zIiwicSI6IldhcyBpc3QgZGFzIOKAnlBoYW50b212aWJyYXRp
b25zLVN5bmRyb23igJw/IiwiYSI6WyJNYW4gc3DDvHJ0IGVpbiBWaWJyaWVyZW4sIGRhcyBlcyBuaWNodCBnaWJ0IiwiRWluIGth
cHV0dGVyIFZpYnJhdGlvbnNtb3RvciIsIlppdHRlcm4gbmFjaCB6dSB2aWVsIEthZmZlZSIsIkVpbiBQZmVpZnRvbiBpbSBPaHIi
XSwiZmFjdCI6IkluIFVtZnJhZ2VuIGdpYnQgZWluIGdyb8OfZXIgVGVpbCBkZXIgSGFuZHludXR6ZXIgYW4sIGRhcyBzY2hvbiBl
cmxlYnQgenUgaGFiZW4uIERhcyBHZWhpcm4gZGV1dGV0IGVpbiBLcmliYmVsbiBhbHMgTmFjaHJpY2h0LiJ9XQ==
', 'base64'), 'UTF8')::jsonb) as x
), up as (
  insert into private.quiz_questions (id, cat, q, a, fact, active)
  select id, cat, q, a, fact, true from src
  on conflict (id) do update
    set cat = excluded.cat, q = excluded.q, a = excluded.a, fact = excluded.fact, active = true
  returning id
)
update private.quiz_questions set active = false where id not in (select id from src);
-- <<< Quiz-Fragen ---------------------------------------------------------
