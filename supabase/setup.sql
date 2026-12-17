-- =====================================================================
-- Seckler Combat – Datenbank (Login, Lobby, Tabelle, 4 gewinnt, Schiffe versenken, Quiz-Duell, Hüpf-Rennen,
-- Seasons, Bier (in der Datenbank heißt die Währung noch „Tokens“), Emoji-Shop, Admin)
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
  created_at timestamptz not null default now(),
  deleted_at timestamptz                 -- vom Admin gelöscht (die Spiele gegen ihn bleiben)
);
alter table public.players add column if not exists deleted_at timestamptz;
-- Name, Emoji und Farbe sind nur unter den aktiven Spielern eindeutig (gelöschte geben sie frei)
drop index if exists public.players_name_uq;
drop index if exists public.players_emoji_uq;
drop index if exists public.players_color_uq;
create unique index if not exists players_name_live_uq  on public.players (lower(name)) where deleted_at is null;
create unique index if not exists players_emoji_live_uq on public.players (emoji)       where deleted_at is null;
create unique index if not exists players_color_live_uq on public.players (color)       where deleted_at is null;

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
-- season: in welcher Season das Spiel beendet wurde (leer = Pause zwischen zwei Seasons)
-- stats:  Kennzahlen für die Rekorde (Züge, Schüsse, richtige Antworten, Zielzeit)
alter table public.matches add column if not exists season int;
alter table public.matches add column if not exists stats jsonb;
create index if not exists matches_finished_idx on public.matches (status, finished_at);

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
-- Emoji, das mit der Einladung mitgeschickt wird
alter table public.challenges add column if not exists emoji text;
alter table public.challenges add column if not exists emoji_tier int;

-- Schiffe versenken: die Flotten sind geheim (von außen nicht lesbar)
create table if not exists private.bs_fleets (
  match_id  uuid not null references public.matches(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  ships     jsonb not null,
  primary key (match_id, player_id)
);

-- Schiffe versenken: Feld der versteckten Bierflasche (auf beiden Meeren dasselbe, geheim bis gefunden)
create table if not exists private.hidden_bottles (
  match_id uuid primary key references public.matches(id) on delete cascade,
  cell     int not null check (cell between 0 and 63)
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
-- wann geantwortet wurde (bei der 🍺-Frage bekommt bei zwei richtigen Antworten der Schnellere die Flasche)
alter table private.quiz_rounds add column if not exists t1 timestamptz;
alter table private.quiz_rounds add column if not exists t2 timestamptz;
create table if not exists private.quiz_seen (
  player_id   uuid not null references public.players(id) on delete cascade,
  question_id int not null,
  seen_at     timestamptz not null default now(),
  primary key (player_id, question_id)
);

-- Seasons: Nr. 0 ist die Beta. Eine Season läuft von starts_at bis ends_at (Mitternacht nach dem
-- gewählten Enddatum); danach wird sie abgeschlossen (closed_at): Pokale, Krone, Sieger-Emoji, Rückblick.
create table if not exists public.seasons (
  num        int primary key,
  name       text not null,
  motto      text not null default '',
  color      text,                       -- Akzentfarbe der Season
  starts_at  timestamptz not null default now(),
  ends_at    timestamptz,                -- leer = offenes Ende (Beta)
  closed_at  timestamptz,
  trophies   boolean not null default true,  -- Beta: keine Pokale
  prize_item int,                        -- Sieger-Emoji (shop_items.id)
  champion   uuid references public.players(id) on delete set null,
  recap      jsonb                       -- Season-Rückblick
);

-- Pokale (Platz 1–3, gleiche Punkte = gleicher Platz)
create table if not exists public.trophies (
  season    int not null references public.seasons(num) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  place     int not null,
  points    int not null default 0,
  primary key (season, player_id)
);

-- Emoji-Shop. kind: 'shop' = immer kaufbar (ab Season 1), 'season' = nur in dieser Season,
-- 'prize' = Sieger-Emoji (nicht kaufbar). active = false: aus dem Shop genommen (wer es hat, behält es).
create table if not exists public.shop_items (
  id         serial primary key,
  emoji      text not null,
  price      int not null default 1 check (price >= 0 and price <= 999),
  kind       text not null default 'shop' check (kind in ('shop', 'season', 'prize')),
  season     int,
  active     boolean not null default true,
  sort       int not null default 0,
  created_at timestamptz not null default now()
);
-- carry: Season-Emoji wird beim Start der nächsten Season nicht ausverkauft, sondern läuft dort weiter
alter table public.shop_items add column if not exists carry boolean not null default false;

create table if not exists public.owned_emojis (
  player_id   uuid not null references public.players(id) on delete cascade,
  item_id     int not null references public.shop_items(id) on delete cascade,
  acquired_at timestamptz not null default now(),
  primary key (player_id, item_id)
);

-- Bier-Konto (in der App heißt die Währung „Bier“): jede Gutschrift/Ausgabe eine Zeile; Kontostand = Summe.
-- kind: starter, wins (je 5 Siege), streak (je 3 Siege am Stück), losses (je 10 Niederlagen),
--       place (Season-Platz 1–3), buy (Emoji gekauft), reset (Neustart mit Season 1),
--       egg (Easter Egg gefunden: je Geheimnis einmal in der Beta und einmal ab Season 1; 3/2/1 Bier je nach Reihenfolge),
--       bottle (Bierflasche im Spiel), quiz7 (Quiz 7 von 7), record (neuer Rekord),
--       clean (Weiße Weste), blitz (Blitzsieg), nofall (Ohne Absturz), king (Königsmörder)
create table if not exists public.token_ledger (
  id         bigserial primary key,
  player_id  uuid not null references public.players(id) on delete cascade,
  amount     int not null,
  kind       text not null,
  ref        text not null,
  created_at timestamptz not null default now(),
  unique (player_id, kind, ref)
);

-- Ankündigung des Admins (Banner in der Lobby)
create table if not exists public.announcements (
  id         serial primary key,
  text       text not null,
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- Emojis, die im Spiel oder auf dem Ergebnis-Bildschirm geschickt wurden
create table if not exists public.reactions (
  id         bigserial primary key,
  match_id   uuid not null references public.matches(id) on delete cascade,
  player_id  uuid not null references public.players(id) on delete cascade,
  emoji      text not null,
  tier       int not null default 1,     -- 1–4: je teurer, desto größer (ab 3 mit Emoji-Regen)
  phase      text not null default 'game' check (phase in ('game', 'result')),
  created_at timestamptz not null default now()
);
create index if not exists reactions_match_idx on public.reactions (match_id, id);

-- Namens- und Emoji-Wechsel (steht einen Tag lang als Hinweis in der Lobby)
create table if not exists public.renames (
  id         bigserial primary key,
  player_id  uuid not null references public.players(id) on delete cascade,
  old_name   text not null,
  old_emoji  text not null,
  new_name   text not null,
  new_emoji  text not null,
  created_at timestamptz not null default now()
);
create index if not exists renames_time_idx on public.renames (created_at);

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
alter table public.seasons       enable row level security;
alter table public.trophies      enable row level security;
alter table public.shop_items    enable row level security;
alter table public.owned_emojis  enable row level security;
alter table public.token_ledger  enable row level security;
alter table public.announcements enable row level security;
alter table public.reactions     enable row level security;
alter table public.renames       enable row level security;
alter table private.hidden_bottles enable row level security;

drop policy if exists "read players" on public.players;
create policy "read players" on public.players for select using (true);
drop policy if exists "read matches" on public.matches;
create policy "read matches" on public.matches for select using (true);
drop policy if exists "read challenges" on public.challenges;
create policy "read challenges" on public.challenges for select using (true);
drop policy if exists "read seasons" on public.seasons;
create policy "read seasons" on public.seasons for select using (true);
drop policy if exists "read trophies" on public.trophies;
create policy "read trophies" on public.trophies for select using (true);
drop policy if exists "read shop" on public.shop_items;
create policy "read shop" on public.shop_items for select using (true);
drop policy if exists "read owned" on public.owned_emojis;
create policy "read owned" on public.owned_emojis for select using (true);
drop policy if exists "read tokens" on public.token_ledger;
create policy "read tokens" on public.token_ledger for select using (true);
drop policy if exists "read announcements" on public.announcements;
create policy "read announcements" on public.announcements for select using (true);
drop policy if exists "read reactions" on public.reactions;
create policy "read reactions" on public.reactions for select using (true);
drop policy if exists "read renames" on public.renames;
create policy "read renames" on public.renames for select using (true);

-- Ewige Tabelle (nur gewertete, beendete Spiele seit dem Start von Season 1 – vorher alles aus der Beta)
-- points = Spielpunkte + Season-Bonus (bonus): je Season-Pokal Platz 1 = 15, Platz 2 = 10, Platz 3 = 5
-- (gleiche Punkte = gleicher Platz = gleicher Bonus; die Beta hat keine Pokale)
create or replace view public.leaderboard with (security_invoker = on) as
select p.id, p.name, p.emoji, p.color,
       count(m.id)                                                  as games,
       count(m.id) filter (where m.winner = p.id)                   as wins,
       count(m.id) filter (where m.is_draw)                         as draws,
       count(m.id) filter (where m.winner is not null and m.winner <> p.id) as losses,
       3 * count(m.id) filter (where m.winner = p.id)
         + count(m.id) filter (where m.is_draw)
         + coalesce((select sum(case t.place when 1 then 15 when 2 then 10 when 3 then 5 else 0 end)
                       from public.trophies t where t.player_id = p.id), 0)  as points,
       coalesce((select sum(case t.place when 1 then 15 when 2 then 10 when 3 then 5 else 0 end)
                   from public.trophies t where t.player_id = p.id), 0)      as bonus
from public.players p
left join public.matches m
  on m.status = 'finished' and m.ranked and (m.p1 = p.id or m.p2 = p.id)
 and m.finished_at >= coalesce((select s.starts_at from public.seasons s where s.num = 1), '-infinity'::timestamptz)
where p.deleted_at is null
group by p.id;

-- Tabelle je Season (alle aktiven Spieler, auch ohne Spiel)
create or replace view public.season_board with (security_invoker = on) as
select s.num as season, p.id, p.name, p.emoji, p.color,
       count(m.id)                                                  as games,
       count(m.id) filter (where m.winner = p.id)                   as wins,
       count(m.id) filter (where m.is_draw)                         as draws,
       count(m.id) filter (where m.winner is not null and m.winner <> p.id) as losses,
       3 * count(m.id) filter (where m.winner = p.id)
         + count(m.id) filter (where m.is_draw)                     as points
from public.seasons s
cross join public.players p
left join public.matches m
  on m.status = 'finished' and m.ranked and m.season = s.num and (m.p1 = p.id or m.p2 = p.id)
where p.deleted_at is null
group by s.num, p.id;

-- Je Spieler und Spiel (seit Season 1 bzw. ganze Beta): Wertung + alle Spiele (plays, auch Freundschaft)
create or replace view public.game_board with (security_invoker = on) as
select x.pid as id, m.game,
       count(*) filter (where m.ranked)                                        as games,
       count(*) filter (where m.ranked and m.winner = x.pid)                   as wins,
       count(*) filter (where m.ranked and m.is_draw)                          as draws,
       count(*) filter (where m.ranked and m.winner is not null and m.winner <> x.pid) as losses,
       3 * count(*) filter (where m.ranked and m.winner = x.pid)
         + count(*) filter (where m.ranked and m.is_draw)                      as points,
       count(*)                                                                as plays
from public.matches m
cross join lateral (values (m.p1), (m.p2)) as x(pid)
join public.players p on p.id = x.pid and p.deleted_at is null
where m.status = 'finished'
  and m.finished_at >= coalesce((select s.starts_at from public.seasons s where s.num = 1), '-infinity'::timestamptz)
group by x.pid, m.game;

-- Rekorde je Spiel (seit Season 1 bzw. ganze Beta, nur Wertungsspiele):
--   fast   4 gewinnt: wenigste Züge bei einem echten Sieg · Schiffe versenken: wenigste Schüsse bei einem echten Sieg
--          · Hüpf-Rennen: schnellste Zielzeit (ms)
--   best   Quiz: meiste richtige Antworten in einem Spiel. Bei 7 von 7 zählt, wer es öfter geschafft hat
--          (times = wie oft); wer gleich oft hat, verliert gegen den, der es zuerst so oft geschafft hat.
--          · Nicklas sucht: Längstes Versteck – so lange (s) war man bei einem echten Sieg versteckt
--   streak längste Siegesserie in diesem Spiel
--   plays  Dauerbrenner: die meisten Spiele
-- Bei Gleichstand zählt, wer es zuerst geschafft hat. Der Halter von fast bzw. best ist der King 👑 des Spiels.
create or replace view public.game_records with (security_invoker = on) as
with pm as (
  select m.id, m.game, m.finished_at, m.ranked, m.end_reason, x.pid,
         coalesce(m.winner = x.pid, false) as won,
         case m.game when 'connect4'   then (m.stats->>('moves' || x.n))::numeric
                     when 'battleship' then (m.stats->>('shots' || x.n))::numeric
                     when 'quiz'       then (m.stats->>('score' || x.n))::numeric
                     when 'jump'       then (m.stats->>('ms' || x.n))::numeric
                     when 'hide'       then (m.stats->>('hid' || x.n))::numeric end as v
    from public.matches m
    cross join lateral (values (1, m.p1), (2, m.p2)) as x(n, pid)
    join public.players p on p.id = x.pid and p.deleted_at is null
   where m.status = 'finished'
     and m.finished_at >= coalesce((select s.starts_at from public.seasons s where s.num = 1), '-infinity'::timestamptz)
), fast as (
  select distinct on (game) game, 'fast'::text as kind, pid, v as value, finished_at as at, null::bigint as times
    from pm
   where ranked and v is not null and game not in ('quiz', 'hide')
     and ((won and end_reason = 'win') or game = 'jump')   -- Aufgeben/Weggehen zählt nicht als schneller Sieg
   order by game, v asc, finished_at asc
), qtop as (
  select game, pid, max(v) as v from pm where ranked and v is not null and game = 'quiz' group by game, pid
), qcount as (
  select q.game, q.pid, q.v, count(*) as times, min(x.finished_at) as first_at, max(x.finished_at) as last_at
    from qtop q join pm x on x.game = q.game and x.pid = q.pid and x.ranked and x.v = q.v
   group by q.game, q.pid, q.v
), best as (
  -- unter 7: wer die Zahl zuerst hatte · bei 7: wer es öfter hat, bei gleich oft: wer zuerst so oft
  select distinct on (game) game, 'best'::text as kind, pid, v as value,
         case when v >= 7 then last_at else first_at end as at, times
    from qcount
   order by game, v desc, case when v >= 7 then times else 1 end desc,
            case when v >= 7 then last_at else first_at end asc
), hbest as (
  -- Nicklas sucht: nur echte Siege (der andere wurde entdeckt)
  select distinct on (game) game, 'best'::text as kind, pid, v as value, finished_at as at, null::bigint as times
    from pm
   where ranked and v is not null and game = 'hide' and won and end_reason = 'win'
   order by game, v desc, finished_at asc
), gi as (
  select game, pid, won, finished_at,
         row_number() over (partition by game, pid order by finished_at, id)
       - row_number() over (partition by game, pid, won order by finished_at, id) as grp
    from pm where ranked
), runs as (
  select game, pid, count(*) as len, max(finished_at) as at from gi where won group by game, pid, grp
), streak as (
  select distinct on (game) game, 'streak'::text as kind, pid, len::numeric as value, at, null::bigint as times
    from runs order by game, len desc, at asc
), pc as (
  select game, pid, count(*) as n, max(finished_at) as at from pm where ranked group by game, pid
), plays as (
  select distinct on (game) game, 'plays'::text as kind, pid, n::numeric as value, at, null::bigint as times
    from pc order by game, n desc, at asc
)
select * from fast union all select * from best union all select * from hbest
union all select * from streak union all select * from plays;

-- Token-Kontostand je Spieler
create or replace view public.token_balances with (security_invoker = on) as
select player_id, sum(amount)::int as balance from public.token_ledger group by player_id;

grant select on public.leaderboard, public.players, public.matches, public.challenges,
                public.season_board, public.game_board, public.game_records, public.token_balances,
                public.seasons, public.trophies, public.shop_items, public.owned_emojis, public.token_ledger,
                public.announcements, public.reactions, public.renames
  to anon, authenticated;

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

-- 3er-Regel: höchstens 3 Wertungsspiele am Stück gegen denselben Gegner, danach Freundschaftsspiele.
-- Die Zählung fängt neu an, sobald einer von beiden gegen jemand anderen gespielt hat,
-- und jeden Tag um 0 Uhr (deutsche Zeit). Ein Spiel zählt zu dem Tag, an dem es gestartet wurde.
-- Ändern: Anzahl in pair_limit(), Uhrzeit in pair_reset_hour() – und den Text in js/rules-data.js.
create or replace function private.pair_limit()
returns int language sql immutable as $$ select 3 $$;

create or replace function private.pair_reset_hour()
returns int language sql immutable as $$ select 0 $$;   -- 0 = Mitternacht, 4 = 4 Uhr morgens …

-- Beginn des laufenden Spieltags (deutsche Zeit, Sommer- und Winterzeit)
create or replace function private.pair_day_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public, private as $$
  select (date_trunc('day', (p_at at time zone 'Europe/Berlin') - make_interval(hours => private.pair_reset_hour()))
          + make_interval(hours => private.pair_reset_hour())) at time zone 'Europe/Berlin';
$$;

-- Wie viele Spiele A und B seit dem letzten Neustart der Zählung gegeneinander hatten
create or replace function private.pair_count(a uuid, b uuid)
returns int language plpgsql security definer set search_path = public, private as $$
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
     and finished_at > t
     and created_at >= private.pair_day_start();
  return n;
end $$;

create or replace function private.pair_ranked(a uuid, b uuid)
returns boolean language sql security definer set search_path = public, private as $$
  select private.pair_count(a, b) < private.pair_limit();
$$;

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

-- Bier gutschreiben (jede Gutschrift gibt es je Spieler, Art und Anlass nur einmal). true = neu gebucht
create or replace function private.award(p uuid, p_amount int, p_kind text, p_ref text)
returns boolean language plpgsql security definer set search_path = public, private as $$
declare n int;
begin
  if p is null or not exists (select 1 from players where id = p and deleted_at is null) then return false; end if;
  insert into token_ledger (player_id, amount, kind, ref) values (p, p_amount, p_kind, p_ref)
  on conflict (player_id, kind, ref) do nothing;
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- Die geltenden Rekorde eines Spiels (fast/best/streak, ohne Dauerbrenner): {kind: {pid, v, t}} (t = wie oft, Quiz)
create or replace function private.records_of(p_game text)
returns jsonb language sql stable security definer set search_path = public, private as $$
  select coalesce(jsonb_object_agg(r.kind, jsonb_build_object('pid', r.pid, 'v', r.value, 't', r.times)), '{}'::jsonb)
    from public.game_records r
   where r.game = p_game and r.kind in ('fast', 'best', 'streak');
$$;

-- Bier-Boni am Ende eines Wertungsspiels (in Freundschaftsspielen gibt es nur die versteckte Bierflasche).
-- Sixpack (+6) für überkrasse Leistungen. Ist der kleinere Bonus eine eigene Leistung (Weiße Weste, Ohne Absturz,
-- Marathon), gibt es ihn zum Sixpack dazu; ist er nur eine kleinere Stufe derselben Sache (Quiz, 4 gewinnt), nicht.
--   Quiz (für beide, wenn alle 7 Fragen gespielt wurden): 7 richtig Sixpack +6 · sonst 4–6 richtig +1
--   nur bei einem echten Sieg (nicht wenn der andere aufgibt oder weggeht):
--   Schiffe versenken: kein eigenes Schiff versenkt (Weiße Weste) +2 · genau 1 eigenes Schiff versenkt +1;
--     dazu Sixpack +6, wenn die eigenen Schiffe kein einziges Mal getroffen wurden (zusammen +8)
--   4 gewinnt: höchstens 6 eigene Steine Sixpack +6 · sonst 7 oder 8 Steine (Blitzsieg) +1
--   Hüpf-Rennen: ohne Absturz +1; dazu Sixpack +6, wenn dabei auch keine Truhe benutzt wurde (zusammen +7)
--   Nicklas sucht: nach mehr als 2 Minuten (Marathon) +1; dazu Sixpack +6, wenn dabei keine Truhe geöffnet
--     wurde (zusammen +7)
--   Königsmörder (Sieg gegen den Season-Ersten) +1 · neuer Rekord +3
-- p_kings: wer vor diesem Spiel die laufende Season anführte; p_rec: Rekorde vor diesem Spiel
create or replace function private.match_bonus(p_match uuid, p_kings uuid[], p_rec jsonb)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; s jsonb; n int; o int; pid uuid; opp uuid; won boolean; ref text := 'match:' || p_match;
        v_new jsonb; k text; v_since timestamptz; v int; v_done boolean;
begin
  select * into m from matches where id = p_match;
  if m.id is null or m.status <> 'finished' or not m.ranked then return; end if;
  s := m.state;
  -- Quiz durchgespielt: alle Fragen aufgelöst (auch wenn danach noch jemand aufgibt)
  v_done := m.game = 'quiz' and (select count(*) from jsonb_array_elements(coalesce(s->'hist', '[]'::jsonb)) e
                                  where not coalesce((e->>'cut')::boolean, false)) >= coalesce((s->>'total')::int, 7);
  for n in 1..2 loop
    o := 3 - n;
    pid := case n when 1 then m.p1 else m.p2 end;
    opp := case n when 1 then m.p2 else m.p1 end;
    won := m.winner = pid and m.end_reason = 'win';
    if v_done then
      v := coalesce((s->>('score' || n))::int, 0);
      if v >= 7 then perform private.award(pid, 6, 'six', ref);
      elsif v >= 4 then perform private.award(pid, 1, 'quiz4', ref);
      end if;
    end if;
    if won then
      if m.game = 'battleship' then
        -- kein einziger Treffer auf die eigenen Schiffe: Sixpack (zusätzlich zur Weißen Weste)
        if jsonb_array_length(coalesce(s->('hits' || o), '[]'::jsonb)) = 0 then perform private.award(pid, 6, 'six', ref); end if;
        v := jsonb_array_length(coalesce(s->('sunk' || o), '[]'::jsonb));   -- eigene Schiffe, die versenkt wurden
        if v = 0 then perform private.award(pid, 2, 'clean', ref);
        elsif v = 1 then perform private.award(pid, 1, 'onesunk', ref);
        end if;
      elsif m.game = 'connect4' then
        v := coalesce((m.stats->>('moves' || n))::int, 99);
        if v <= 6 then perform private.award(pid, 6, 'six', ref);
        elsif v <= 8 then perform private.award(pid, 1, 'blitz', ref);
        end if;
      elsif m.game = 'jump' and s->>('falls' || n) is not null and (s->>('falls' || n))::int = 0 then
        -- ohne Absturz und dazu ohne eine einzige Truhe: Sixpack (zusätzlich zu Ohne Absturz)
        if jsonb_array_length(coalesce(s->('items' || n), '[]'::jsonb)) = 0 then perform private.award(pid, 6, 'six', ref); end if;
        perform private.award(pid, 1, 'nofall', ref);
      elsif m.game = 'hide' and coalesce((s->>('f' || o))::int, 0) > 120000 then
        -- Marathon und dazu keine Truhe geöffnet: Sixpack (zusätzlich zum Marathon)
        if not exists (select 1 from jsonb_array_elements(coalesce(s->'chests', '[]'::jsonb)) e where (e->>'by')::int = n)
          then perform private.award(pid, 6, 'six', ref);
        end if;
        perform private.award(pid, 1, 'marathon', ref);
      end if;
      if opp = any(coalesce(p_kings, '{}'::uuid[])) then
        perform private.award(pid, 1, 'king', ref);
      end if;
    end if;
  end loop;

  -- Neuer Rekord: nur wenn es schon einen gab und er echt verbessert wurde (Gleichstand zählt nicht).
  -- Quiz bei 7 von 7: verbessert, wer es jetzt öfter geschafft hat als der bisherige Rekord.
  if p_rec is not null then
    v_new := private.records_of(m.game);
    foreach k in array array['fast', 'best', 'streak'] loop
      continue when not (p_rec ? k and v_new ? k);
      pid := (v_new->k->>'pid')::uuid;
      continue when pid is distinct from m.p1 and pid is distinct from m.p2;
      continue when not coalesce(case
        when k = 'fast' then (v_new->k->>'v')::numeric < (p_rec->k->>'v')::numeric
        when k = 'best' then (v_new->k->>'v')::numeric > (p_rec->k->>'v')::numeric
          or (m.game = 'quiz' and (v_new->k->>'v')::numeric >= 7 and (v_new->k->>'v')::numeric = (p_rec->k->>'v')::numeric
              and coalesce((v_new->k->>'t')::int, 0) > coalesce((p_rec->k->>'t')::int, 0))
        else (v_new->k->>'v')::numeric > (p_rec->k->>'v')::numeric end, false);
      if k = 'streak' then
        -- je Siegesserie nur einmal: seit dem letzten Spiel (dieser Art), das nicht gewonnen wurde
        select coalesce(max(x.finished_at), private.epoch()) into v_since
          from matches x
         where x.status = 'finished' and x.ranked and x.game = m.game and x.id <> m.id
           and (x.p1 = pid or x.p2 = pid) and x.winner is distinct from pid
           and x.finished_at >= private.epoch();
        continue when exists (select 1 from token_ledger l
                               where l.player_id = pid and l.kind = 'record' and l.ref like 'match:%:streak'
                                 and l.created_at > v_since);
      end if;
      perform private.award(pid, 3, 'record', ref || ':' || k);
    end loop;
  end if;
end $$;

create or replace function private.finish(p_match uuid, p_winner uuid, p_draw boolean, p_reason text)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; v_fleets jsonb; r private.quiz_rounds; qq private.quiz_questions;
        v_cur int; v_kings uuid[]; v_rec jsonb; v_cell int;
begin
  select * into m from matches where id = p_match;
  if m.id is null or m.status <> 'active' then return; end if;
  -- für die Boni: wer führt die laufende Season an, welche Rekorde gelten (beides vor diesem Spiel)
  if p_reason = 'win' and p_winner is not null then
    v_cur := private.current_season();
    if v_cur is not null then
      select array_agg(st.pid) into v_kings from private.season_standings(v_cur) st
       where st.place = 1 and st.points > 0;
    end if;
  end if;
  if m.ranked then v_rec := private.records_of(m.game); end if;

  if m.game = 'battleship' then
    -- Am Ende werden beide Flotten aufgedeckt – und wo die Bierflasche lag, falls sie keiner gefunden hat
    select coalesce(jsonb_object_agg(case when f.player_id = m.p1 then '1' else '2' end, f.ships), '{}'::jsonb)
      into v_fleets from private.bs_fleets f where f.match_id = p_match;
    m.state := jsonb_set(m.state, '{fleets}', v_fleets);
    if m.state ? 'bottle' and m.state->'bottle'->>'by' is null then
      select b.cell into v_cell from private.hidden_bottles b where b.match_id = p_match;
      if v_cell is not null then
        m.state := m.state || jsonb_build_object('bottle', jsonb_build_object('cell', v_cell, 'by', null));
      end if;
    end if;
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
         finished_at = now(), turn = null, turn_deadline = null, state = m.state,
         season = private.current_season(), stats = private.match_stats(m.game, m.state)
   where id = p_match;
  -- Bier für Meilensteine (5 Siege, Siegesserien, 10 Niederlagen)
  if m.ranked then
    perform private.sync_tokens(m.p1);
    perform private.sync_tokens(m.p2);
  end if;
  -- Bier-Boni (nur in Wertungsspielen)
  perform private.match_bonus(p_match, v_kings, v_rec);
end $$;

-- Kennzahlen eines beendeten Spiels für die Rekorde
create or replace function private.match_stats(p_game text, st jsonb)
returns jsonb language sql immutable as $$
  select case p_game
    when 'connect4' then jsonb_build_object(
      'moves1', (select count(*) from jsonb_array_elements_text(coalesce(st->'board', '[]'::jsonb)) as e(v) where e.v = '1'),
      'moves2', (select count(*) from jsonb_array_elements_text(coalesce(st->'board', '[]'::jsonb)) as e(v) where e.v = '2'))
    when 'battleship' then jsonb_build_object(
      'shots1', jsonb_array_length(coalesce(st->'hits1', '[]'::jsonb)) + jsonb_array_length(coalesce(st->'miss1', '[]'::jsonb)),
      'shots2', jsonb_array_length(coalesce(st->'hits2', '[]'::jsonb)) + jsonb_array_length(coalesce(st->'miss2', '[]'::jsonb)))
    when 'quiz' then jsonb_build_object(
      'score1', coalesce((st->>'score1')::int, 0), 'score2', coalesce((st->>'score2')::int, 0))
    when 'jump' then jsonb_build_object('ms1', st->'f1', 'ms2', st->'f2')
    -- Nicklas sucht: wie lange (s) der Sieger versteckt war = bis der andere entdeckt wurde
    when 'hide' then jsonb_build_object(
      'hid1', case when st->>'f2' is not null and (st->>'f1' is null
                    or round((st->>'f1')::numeric / 100) > round((st->>'f2')::numeric / 100))
                   then floor((st->>'f2')::numeric / 1000)::int end,
      'hid2', case when st->>'f1' is not null and (st->>'f2' is null
                    or round((st->>'f2')::numeric / 100) > round((st->>'f1')::numeric / 100))
                   then floor((st->>'f1')::numeric / 1000)::int end)
    else '{}'::jsonb end;
$$;

-- Ab wann zählen ewige Tabelle, Rekorde und Tokens: ab dem Start von Season 1 (vorher: die ganze Beta)
create or replace function private.epoch()
returns timestamptz language sql stable security definer set search_path = public, private as $$
  select coalesce((select starts_at from seasons where num = 1), '-infinity'::timestamptz);
$$;

-- 0 in der Beta, 1 ab Season 1 (für das Startgeschenk)
create or replace function private.epoch_num()
returns int language sql stable security definer set search_path = public, private as $$
  select case when exists (select 1 from seasons where num >= 1) then 1 else 0 end;
$$;

-- Die gerade laufende Season (leer = Pause zwischen zwei Seasons)
create or replace function private.current_season()
returns int language sql stable security definer set search_path = public, private as $$
  select num from seasons
   where closed_at is null and starts_at <= now() and (ends_at is null or ends_at > now())
   order by num desc limit 1;
$$;

-- Bier für Meilensteine, berechnet aus allen Wertungsspielen seit dem Start der Zählung:
-- jeder 5. Sieg +1, jede 10. Niederlage +1, Siegesserie: 3 am Stück +2, 6 +4, 9 +8, 12 +16, danach alle 3 Siege +16
-- (Serien-Gutschriften von vor dieser Regel bleiben, wie sie waren).
-- Fehlt eine Gutschrift, wird sie nachgetragen; doppelt gibt es nichts (eindeutig je Spiel).
create or replace function private.sync_tokens(p uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare v_epoch timestamptz := private.epoch();
begin
  if not exists (select 1 from players where id = p and deleted_at is null) then return; end if;
  insert into token_ledger (player_id, amount, kind, ref)
  select p, x.amount, x.kind, 'match:' || x.id
    from (
      with pm as (
        select m.id, m.finished_at,
               case when m.winner = p then 'w' when m.is_draw then 'd' else 'l' end as res
          from matches m
         where m.status = 'finished' and m.ranked and (m.p1 = p or m.p2 = p) and m.finished_at >= v_epoch
      ), num as (
        select id, res, finished_at,
               count(*) filter (where res = 'w') over (order by finished_at, id) as wins_so_far,
               count(*) filter (where res = 'l') over (order by finished_at, id) as losses_so_far,
               row_number() over (order by finished_at, id)
                 - row_number() over (partition by res order by finished_at, id) as grp
          from pm
      ), runs as (
        select id, res, wins_so_far, losses_so_far,
               row_number() over (partition by res, grp order by finished_at, id) as run
          from num
      )
      select id, 'wins' as kind, 1 as amount from runs where res = 'w' and wins_so_far % 5 = 0
      union all
      -- Siegesserie: 3 am Stück +2, 6 +4, 9 +8, 12 +16, danach alle 3 weiteren Siege +16
      select id, 'streak', least(16, power(2, run / 3)::int) from runs where res = 'w' and run % 3 = 0
      union all
      select id, 'losses', 1 from runs where res = 'l' and losses_so_far % 10 = 0
    ) x
  on conflict (player_id, kind, ref) do nothing;
end $$;

-- Endstand einer Season: Platz nach Punkten (gleiche Punkte = gleicher Platz);
-- pos = Reihenfolge für Krone und Sieger-Emoji (Punkte, dann mehr Siege, dann weniger Spiele)
create or replace function private.season_standings(p_num int)
returns table (pid uuid, games int, wins int, draws int, losses int, points int, place int, pos int)
language sql stable security definer set search_path = public, private as $$
  with mm as (
    select x.id as player, m.winner, m.is_draw
      from matches m
      cross join lateral (values (m.p1), (m.p2)) as x(id)
     where m.status = 'finished' and m.ranked and m.season = p_num
  ), st as (
    select mm.player,
           count(*)::int as g,
           (count(*) filter (where mm.winner = mm.player))::int as w,
           (count(*) filter (where mm.is_draw))::int as d,
           (count(*) filter (where mm.winner is not null and mm.winner <> mm.player))::int as l
      from mm
     group by mm.player
  )
  select st.player, st.g, st.w, st.d, st.l, 3 * st.w + st.d,
         (rank() over (order by 3 * st.w + st.d desc))::int,
         (row_number() over (order by 3 * st.w + st.d desc, st.w desc, st.g asc, lower(pl.name)))::int
    from st join players pl on pl.id = st.player and pl.deleted_at is null;
$$;

-- Season-Rückblick (wird beim Abschluss gespeichert). Spiele zählen nur als Wertungsspiele.
create or replace function private.season_recap(p_num int)
returns jsonb language sql stable security definer set search_path = public, private as $$
  with mm as (
    select m.id, m.game, m.ranked, m.finished_at, m.end_reason, x.n, x.pid, m.stats,
           coalesce(m.winner = x.pid, false) as won
      from matches m
      cross join lateral (values (1, m.p1), (2, m.p2)) as x(n, pid)
      join players pl on pl.id = x.pid and pl.deleted_at is null
     where m.status = 'finished' and m.season = p_num and m.ranked
  ), most as (
    select pid, count(*) as n from mm group by pid order by n desc, pid limit 1
  ), fav as (
    select game, count(distinct id) as n from mm group by game order by n desc, game limit 1
  ), gi as (
    select pid, won, finished_at,
           row_number() over (partition by pid order by finished_at, id)
         - row_number() over (partition by pid, won order by finished_at, id) as grp
      from mm where ranked
  ), streak as (
    select pid, count(*) as n from gi where won group by pid, grp order by n desc, min(finished_at) limit 1
  ), emo as (
    select r.player_id as pid, count(*) as n
      from reactions r
      join matches m on m.id = r.match_id and m.season = p_num
      join players pl on pl.id = r.player_id and pl.deleted_at is null
     group by r.player_id order by n desc, r.player_id limit 1
  ), quiz as (
    select pid, (stats->>('score' || n))::int as n from mm
     where game = 'quiz' and stats->>('score' || n) is not null
     order by 2 desc, finished_at limit 1
  ), jump as (
    select pid, (stats->>('ms' || n))::int as n from mm
     where game = 'jump' and stats->>('ms' || n) is not null and jsonb_typeof(stats->('ms' || n)) = 'number'
     order by 2 asc, finished_at limit 1
  ), hide as (
    select pid, (stats->>('hid' || n))::int as n from mm
     where game = 'hide' and won and end_reason = 'win' and jsonb_typeof(stats->('hid' || n)) = 'number'
     order by 2 desc, finished_at limit 1
  )
  select jsonb_build_object(
    'games',  (select count(distinct id) from mm),
    'most',   (select jsonb_build_object('p', pid, 'n', n) from most),
    'fav',    (select jsonb_build_object('g', game, 'n', n) from fav),
    'streak', (select jsonb_build_object('p', pid, 'n', n) from streak),
    'emojis', (select jsonb_build_object('p', pid, 'n', n) from emo),
    'quiz',   (select jsonb_build_object('p', pid, 'n', n) from quiz),
    'jump',   (select jsonb_build_object('p', pid, 'n', n) from jump),
    'hide',   (select jsonb_build_object('p', pid, 'n', n) from hide));
$$;

-- Season abschließen: Pokale für Platz 1–3, Tokens (+5/+3/+1), Krone und Sieger-Emoji für Platz 1,
-- Rückblick. In der Beta gibt es keine Pokale.
create or replace function private.close_season(p_num int)
returns void language plpgsql security definer set search_path = public, private as $$
declare s seasons; v_champ uuid; r record;
begin
  select * into s from seasons where num = p_num for update;
  if s.num is null or s.closed_at is not null then return; end if;
  if s.trophies then
    -- Pokale und Tokens nur mit mindestens 1 Punkt
    for r in select * from private.season_standings(p_num) where place <= 3 and points > 0 loop
      insert into trophies (season, player_id, place, points) values (p_num, r.pid, r.place, r.points)
        on conflict (season, player_id) do nothing;
      insert into token_ledger (player_id, amount, kind, ref)
      values (r.pid, case r.place when 1 then 5 when 2 then 3 else 1 end, 'place', 'season:' || p_num)
        on conflict (player_id, kind, ref) do nothing;
    end loop;
    select st.pid into v_champ from private.season_standings(p_num) st where st.pos = 1 and st.points > 0;
    if v_champ is not null and s.prize_item is not null then
      insert into owned_emojis (player_id, item_id) values (v_champ, s.prize_item) on conflict do nothing;
    end if;
  end if;
  update seasons set closed_at = now(), champion = v_champ, recap = private.season_recap(p_num)
   where num = p_num;
end $$;

-- Abgelaufene Seasons abschließen (läuft bei jedem App-Abruf mit)
create or replace function private.season_tick()
returns void language plpgsql security definer set search_path = public, private as $$
declare n int;
begin
  for n in select num from seasons
            where closed_at is null and ends_at is not null and ends_at <= now() order by num loop
    perform private.close_season(n);
  end loop;
end $$;

-- Nur für den Admin; mit p_pin wird zusätzlich seine PIN geprüft
create or replace function private.require_admin(p_token uuid, p_pin text)
returns uuid language plpgsql security definer set search_path = public, private, extensions as $$
declare me uuid := private.player_from_token(p_token); v_hash text;
begin
  if not exists (select 1 from players where id = me and is_admin and deleted_at is null) then
    raise exception 'not_admin';
  end if;
  if p_pin is not null then
    select pin_hash into v_hash from private.player_secrets where player_id = me;
    if v_hash is null or v_hash <> crypt(p_pin, v_hash) then raise exception 'wrong_pin'; end if;
  end if;
  return me;
end $$;

-- Wie groß ein Emoji im Spiel erscheint: je teurer, desto größer (Sieger-Emoji = ganz groß)
create or replace function private.emoji_tier(p_kind text, p_price int)
returns int language sql immutable as $$
  select case when p_kind = 'prize' or p_price >= 10 then 4
              when p_price >= 5 then 3
              when p_price >= 3 then 2
              else 1 end;
$$;

-- Prüft ein einzelnes Emoji (grob: 1–16 Zeichen, keine Buchstaben/Ziffern/Leerzeichen)
create or replace function private.valid_emoji(e text)
returns boolean language sql immutable as $$
  select e is not null and char_length(e) between 1 and 16 and e !~ '[[:alnum:][:space:]]';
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

-- Setzt einen Stein für den Spieler, der dran ist (ohne Rechteprüfung).
-- Landet er auf dem Feld der Bierflasche (state.bottle.cell, obere Hälfte), gehört sie diesem Spieler.
create or replace function private.c4_apply(p_match uuid, p_col int)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; b jsonb; r int; row_found int := -1; who int; w int; st jsonb;
begin
  select * into m from matches where id = p_match;
  b := m.state->'board';
  for r in reverse 5..0 loop
    if (b->>(r*7+p_col))::int = 0 then row_found := r; exit; end if;
  end loop;
  if row_found < 0 then raise exception 'column_full'; end if;

  who := case when m.turn = m.p1 then 1 else 2 end;
  b := jsonb_set(b, array[(row_found*7+p_col)::text], to_jsonb(who));
  st := jsonb_set(jsonb_set(m.state, '{board}', b), '{last}', to_jsonb(row_found*7+p_col));
  if jsonb_typeof(st->'bottle') = 'object' and st->'bottle'->>'by' is null
     and (st->'bottle'->>'cell')::int = row_found*7+p_col then
    st := st || jsonb_build_object('bottle', (st->'bottle') || jsonb_build_object('by', who));
    perform private.award(m.turn, 1, 'bottle', 'match:' || p_match);
  end if;
  update matches set state = st where id = p_match;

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

-- Schiffe versenken: Feld für die versteckte Bierflasche, wenn beide Flotten stehen.
-- Am liebsten auf freiem Wasser – auf beiden Meeren kein Schiff und auch keins daneben (auch nicht
-- schräg). So kann keiner die Flasche verlieren, weil das Wasser rund um ein versenktes Schiff
-- gesperrt wird. Gibt es so ein Feld nicht (selten), dann Wasser auf beiden Meeren mit möglichst
-- wenig Schiffsteilen drumherum.
create or replace function private.bs_bottle_cell(p_match uuid)
returns int language sql volatile security definer set search_path = public, private as $$
  with ship as (
    select distinct e.v::int as cell
      from private.bs_fleets f, jsonb_array_elements(f.ships) as s(ship), jsonb_array_elements_text(s.ship) as e(v)
     where f.match_id = p_match
  ), cand as (
    select c.cell,
           (select count(*) from ship x
             where abs(x.cell / 8 - c.cell / 8) <= 1 and abs(x.cell % 8 - c.cell % 8) <= 1) as near
      from generate_series(0, 63) as c(cell)
     where not exists (select 1 from ship x where x.cell = c.cell)
  )
  select cell from cand order by near, random() limit 1;
$$;

-- Spieler n ist fertig mit Setzen; sind beide fertig, beginnt die Schlacht
create or replace function private.bs_set_ready(p_match uuid, n text)
returns void language plpgsql security definer set search_path = public, private as $$
declare st jsonb; v_cell int;
begin
  select state into st from matches where id = p_match;
  st := jsonb_set(st, array['ready' || n], 'true'::jsonb);
  st := jsonb_set(st, '{seq}', to_jsonb(coalesce((st->>'seq')::int, 0) + 1));
  if coalesce((st->>'ready1')::boolean, false) and coalesce((st->>'ready2')::boolean, false) then
    st := jsonb_set(st, '{phase}', '"battle"'::jsonb);
    -- Bierflasche (wenn dieses Spiel eine hat): erst jetzt verstecken, wo beide Flotten feststehen
    if jsonb_typeof(st->'bottle') = 'object' and st->'bottle'->>'by' is null then
      v_cell := private.bs_bottle_cell(p_match);
      if v_cell is not null then
        insert into private.hidden_bottles (match_id, cell) values (p_match, v_cell)
          on conflict (match_id) do update set cell = excluded.cell;
      end if;
    end if;
    update matches
       set state = st, turn = case when random() < 0.5 then p1 else p2 end,
           turn_deadline = now() + interval '20 seconds'
     where id = p_match;
  else
    update matches set state = st where id = p_match;
  end if;
end $$;

-- Schuss für den Spieler, der dran ist. Treffer = nochmal, daneben = Gegner ist dran.
-- Wer als Erster das Feld der versteckten Bierflasche beschießt, bekommt sie (ganz normaler Schuss).
create or replace function private.bs_shot(p_match uuid, p_cell int)
returns text language plpgsql security definer set search_path = public, private as $$
declare m matches; n text; target uuid; fleet jsonb; st jsonb; ship jsonb; hits jsonb;
        is_hit boolean; sunk boolean := false; v_bottle int;
begin
  select * into m from matches where id = p_match;
  n := case when m.turn = m.p1 then '1' else '2' end;
  target := case when n = '1' then m.p2 else m.p1 end;
  select f.ships into fleet from private.bs_fleets f where f.match_id = p_match and f.player_id = target;
  st := m.state;
  if jsonb_typeof(st->'bottle') = 'object' and st->'bottle'->>'by' is null then
    select b.cell into v_bottle from private.hidden_bottles b where b.match_id = p_match;
    if v_bottle = p_cell then
      st := st || jsonb_build_object('bottle', jsonb_build_object('cell', p_cell, 'by', n::int));
      perform private.award(m.turn, 1, 'bottle', 'match:' || p_match);
    end if;
  end if;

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

-- Quiz: 7 Fragen für ein Spiel auswählen: 2× Liebe & Sex, 2× Körper & Klo und 3 aus
-- verschiedenen anderen Themen. Innerhalb eines Themas zuerst Fragen, die keiner der beiden
-- schon hatte, dann die, die am längsten her sind. Fehlt ein Thema, wird mit dem Rest aufgefüllt.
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
    select id, cat, seen, last_seen, r,
           row_number() over (partition by cat order by seen, last_seen, r) as rn
      from c
  ), pick as (
    select id from ranked
     order by case when rn <= case when cat in ('sex', 'klo') then 2 else 1 end
                   then (cat not in ('sex', 'klo'))::int  -- 0: die 2+2 festen, 1: je Thema eine
                   else 2 end,                             -- 2: Rest, falls Themen fehlen
              seen, last_seen, r
     limit 7
  )
  insert into private.quiz_rounds (match_id, qi, question_id, perm)
  select p_match, (row_number() over (order by random()))::int - 1, id, private.quiz_shuffle()
    from pick;
  get diagnostics n = row_count;
  return n;
end $$;

-- Quiz: Frage Nr. p_qi zeigen (30 Sekunden). Die richtige Antwort bleibt geheim.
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
           'done1', false, 'done2', false, 'go1', false, 'go2', false,
           'seq', coalesce((m.state->>'seq')::int, 0) + 1),
         turn_deadline = now() + interval '30 seconds'
   where id = p_match;
  insert into private.quiz_seen (player_id, question_id, seen_at)
  values (m.p1, qq.id, now()), (m.p2, qq.id, now())
  on conflict (player_id, question_id) do update set seen_at = excluded.seen_at;
end $$;

-- Quiz: Auflösung der aktuellen Frage (höchstens 8 Sekunden – haben beide „Weiter“ gedrückt, geht es
-- sofort weiter): richtige Antwort, wer was getippt hat, Fakt, Punkte
-- Bei der 🍺-Frage (state.bottle.qi) bekommt die Bierflasche, wer richtig antwortet – haben beide
-- richtig, der Schnellere (bottle.by = 1/2, 0 = keiner).
create or replace function private.quiz_reveal(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; st jsonb; r private.quiz_rounds; qq private.quiz_questions; ok int; v_by int;
begin
  select * into m from matches where id = p_match;
  st := m.state;
  if st->>'phase' is distinct from 'question' then return; end if;
  select * into r from private.quiz_rounds where match_id = p_match and qi = (st->>'qi')::int;
  if r.match_id is null then return; end if;
  select * into qq from private.quiz_questions where id = r.question_id;
  ok := array_position(r.perm, 1) - 1;
  if jsonb_typeof(st->'bottle') = 'object' and st->'bottle'->>'by' is null
     and (st->'bottle'->>'qi')::int = r.qi then
    v_by := case when r.c1 = ok and r.c2 = ok then
                   case when coalesce(r.t2, 'infinity') < coalesce(r.t1, 'infinity') then 2 else 1 end
                 when r.c1 = ok then 1
                 when r.c2 = ok then 2
                 else 0 end;
    st := st || jsonb_build_object('bottle', (st->'bottle') || jsonb_build_object('by', v_by));
    if v_by > 0 then
      perform private.award(case v_by when 1 then m.p1 else m.p2 end, 1, 'bottle', 'match:' || p_match);
    end if;
  end if;
  st := st || jsonb_build_object(
    'phase', 'reveal', 'go1', false, 'go2', false,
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

-- Hüpf-Rennen: Ablauf
--   phase 'wait': warten, bis beide Handys die Strecke geladen haben (höchstens 15 Sekunden)
--   phase 'race': Start um state.start (vorher zählen die Handys 3-2-1), höchstens 3 Minuten
-- state: seed/goal (daraus baut jedes Handy dieselbe Strecke), h1/h2 (aktuelle Höhe),
--        f1/f2 (Zielzeit in ms), items1/items2 (eingesammelte Symbole), hits (Störaktionen)
create or replace function private.jump_start(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
begin
  update matches
     set state = state || jsonb_build_object('phase', 'race', 'start', now() + interval '4 seconds',
                                             'seq', coalesce((state->>'seq')::int, 0) + 1),
         turn_deadline = now() + interval '4 seconds' + interval '3 minutes'
   where id = p_match and state->>'phase' = 'wait';
end $$;

-- Hüpf-Rennen: Ergebnis. Wer zuerst im Ziel ist, gewinnt. Unentschieden nur bei exakt gleicher Zeit,
-- so wie sie die App zeigt (auf die Zehntelsekunde gerundet: 61,3 s und 61,3 s – aber 61,3 gegen
-- 61,4 gewinnt der Schnellere); nach 3 Minuten ohne Ziel ebenfalls unentschieden.
create or replace function private.jump_decide(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; f1 int; f2 int;
begin
  select * into m from matches where id = p_match;
  if m.status <> 'active' then return; end if;
  f1 := (m.state->>'f1')::int;
  f2 := (m.state->>'f2')::int;
  if f1 is not null and f2 is not null then
    if round(f1 / 100.0) = round(f2 / 100.0) then perform finish(p_match, null, true, 'draw');
    elsif f1 < f2 then perform finish(p_match, m.p1, false, 'win');
    else perform finish(p_match, m.p2, false, 'win');
    end if;
  elsif f1 is not null then perform finish(p_match, m.p1, false, 'win');
  elsif f2 is not null then perform finish(p_match, m.p2, false, 'win');
  else perform finish(p_match, null, true, 'time');
  end if;
end $$;

-- Nicklas sucht: Ablauf
--   phase 'wait': warten, bis beide Handys die Karte geladen haben (höchstens 15 Sekunden)
--   phase 'run':  Start um state.start (vorher zählen die Handys 3-2-1), höchstens 3 Minuten
-- state: seed (daraus baut jedes Handy dieselbe Karte und dieselbe Runde von Nicklas),
--        f1/f2 (entdeckt nach … ms), path1/path2 (die letzten Schritte – nur für die Zeitlupe am Ende),
--        chests (geöffnete Truhen {id, by, k, at}), hits (Störaktionen {to, by, k, id, at}; to 0 = Rampenlicht für beide)
create or replace function private.hide_start(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
begin
  update matches
     set state = state || jsonb_build_object('phase', 'run', 'start', now() + interval '4 seconds',
                                             'seq', coalesce((state->>'seq')::int, 0) + 1),
         turn_deadline = now() + interval '4 seconds' + interval '3 minutes'
   where id = p_match and state->>'phase' = 'wait';
end $$;

-- Nicklas sucht: Ergebnis. Wer zuerst entdeckt wird, verliert. Unentschieden, wenn beide in derselben
-- Zehntelsekunde entdeckt werden (so wie die App die Zeit zeigt) oder nach 3 Minuten keiner.
create or replace function private.hide_decide(p_match uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare m matches; f1 int; f2 int;
begin
  select * into m from matches where id = p_match;
  if m.status <> 'active' then return; end if;
  f1 := (m.state->>'f1')::int;
  f2 := (m.state->>'f2')::int;
  if f1 is not null and f2 is not null then
    if round(f1 / 100.0) = round(f2 / 100.0) then perform finish(p_match, null, true, 'draw');
    elsif f1 < f2 then perform finish(p_match, m.p2, false, 'win');
    else perform finish(p_match, m.p1, false, 'win');
    end if;
  elsif f1 is not null then perform finish(p_match, m.p2, false, 'win');
  elsif f2 is not null then perform finish(p_match, m.p1, false, 'win');
  else perform finish(p_match, null, true, 'time');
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
  elsif m.game = 'jump' then
    -- Warten zu lange -> trotzdem starten; Rennen: Wartezeit nach dem ersten Zieleinlauf vorbei
    -- oder 3 Minuten um -> Ergebnis
    if m.state->>'phase' = 'wait' then perform jump_start(p_match);
    else perform jump_decide(p_match);
    end if;
  elsif m.game = 'hide' then
    -- Warten zu lange -> trotzdem starten; sonst: Wartezeit nach dem ersten Entdecken vorbei
    -- oder 3 Minuten um -> Ergebnis
    if m.state->>'phase' = 'wait' then perform hide_start(p_match);
    else perform hide_decide(p_match);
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
  if lower(v_name) = 'ehemaliger spieler'
     or exists (select 1 from players where lower(name) = lower(v_name) and deleted_at is null) then
    raise exception 'name_taken';
  end if;
  if exists (select 1 from players where emoji = p_emoji and deleted_at is null) then raise exception 'emoji_taken'; end if;
  if exists (select 1 from players where lower(color) = lower(p_color) and deleted_at is null) then raise exception 'color_taken'; end if;

  insert into players (name, emoji, color) values (v_name, p_emoji, upper(p_color)) returning id into v_id;
  insert into private.player_secrets (player_id, pin_hash) values (v_id, crypt(p_pin, gen_salt('bf')));
  insert into private.sessions (player_id) values (v_id) returning token into v_token;
  -- Startgeschenk: 3 Tokens
  insert into token_ledger (player_id, amount, kind, ref)
  values (v_id, 3, 'starter', 'epoch:' || private.epoch_num())
  on conflict (player_id, kind, ref) do nothing;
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

-- 3er-Regel für die Anzeige: gegen jeden Kollegen „Wertungsspiel 2 von 3“ bzw. Freundschaftsspiel
create or replace function public.pair_infos(p_token uuid)
returns jsonb language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); lim int := private.pair_limit();
begin
  return jsonb_build_object('limit', lim, 'reset_hour', private.pair_reset_hour(), 'players',
    coalesce((select jsonb_object_agg(x.id, jsonb_build_object('ranked', x.n < lim, 'next', x.n + 1))
                from (select p.id, private.pair_count(me, p.id) as n
                        from players p where p.id <> me and p.deleted_at is null) x), '{}'::jsonb));
end $$;

-- Einladung zu einem Spiel, optional mit einem eigenen Emoji (p_item = shop_items.id)
drop function if exists public.send_challenge(uuid, uuid, text);
create or replace function public.send_challenge(p_token uuid, p_to uuid, p_game text, p_item int default null)
returns uuid language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); v_id uuid; v_emoji text; v_tier int;
begin
  if p_game not in ('connect4', 'battleship', 'quiz', 'jump', 'hide') then raise exception 'unknown_game'; end if;
  if p_to = me then raise exception 'self'; end if;
  if not exists (select 1 from players where id = p_to and deleted_at is null) then raise exception 'unknown_player'; end if;
  if p_item is not null then
    select i.emoji, private.emoji_tier(i.kind, i.price) into v_emoji, v_tier
      from shop_items i join owned_emojis o on o.item_id = i.id and o.player_id = me
     where i.id = p_item;
    if v_emoji is null then raise exception 'not_owned'; end if;
  end if;
  perform private.cleanup_stale();
  if private.is_busy(me) then raise exception 'you_busy'; end if;
  if private.is_busy(p_to) then raise exception 'opponent_busy'; end if;

  update challenges set status = 'cancelled' where from_player = me and status = 'pending';
  insert into challenges (from_player, to_player, game, emoji, emoji_tier)
  values (me, p_to, p_game, v_emoji, v_tier) returning id into v_id;
  return v_id;
end $$;

create or replace function public.cancel_challenge(p_token uuid, p_challenge uuid)
returns void language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token);
begin
  update challenges set status = 'cancelled'
   where id = p_challenge and from_player = me and status = 'pending';
end $$;

-- Etwa jedes 2. Spiel hat eine Bierflasche (state.bottle): 4 gewinnt sichtbar in der oberen Hälfte,
-- Schiffe versenken versteckt (Feld in private.hidden_bottles), Quiz eine 🍺-Frage, Hüpf-Rennen
-- irgendwo an einer schweren Stelle, Nicklas sucht nach 20–40 s direkt hinter Nicklas
-- (bei den beiden letzten rechnen die Handys Platz und Zeitpunkt aus dem seed aus).
create or replace function public.respond_challenge(p_token uuid, p_challenge uuid, p_accept boolean)
returns uuid language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); ch challenges; v_match uuid; v_state jsonb;
        v_turn uuid; v_deadline timestamptz; v_n int; v_bottle boolean := random() < 0.5;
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
    -- kurzer Countdown (+ Zeit zum Laden; „Los“ von beiden startet sofort), dann 7 Fragen mit je 30 Sekunden
    v_state := jsonb_build_object('phase', 'intro', 'qi', -1, 'total', 7, 'score1', 0, 'score2', 0,
      'done1', false, 'done2', false, 'go1', false, 'go2', false, 'hist', '[]'::jsonb, 'seq', 0);
    v_turn := null;
    v_deadline := now() + interval '7 seconds';
  elsif ch.game = 'jump' then
    -- erst warten, bis beide die Strecke geladen haben (höchstens 15 Sekunden), dann Countdown
    v_state := jsonb_build_object('phase', 'wait', 'seed', floor(random() * 2147483647)::bigint, 'goal', 2100,
      'ready1', false, 'ready2', false, 'start', null, 'h1', 0, 'h2', 0, 'f1', null, 'f2', null,
      'items1', '[]'::jsonb, 'items2', '[]'::jsonb, 'hits', '[]'::jsonb, 'seq', 0);
    v_turn := null;
    v_deadline := now() + interval '15 seconds';
  elsif ch.game = 'hide' then
    -- erst warten, bis beide die Karte geladen haben (höchstens 15 Sekunden), dann Countdown
    v_state := jsonb_build_object('phase', 'wait', 'seed', floor(random() * 2147483647)::bigint,
      'ready1', false, 'ready2', false, 'start', null, 'f1', null, 'f2', null,
      'chests', '[]'::jsonb, 'hits', '[]'::jsonb, 'seq', 0);
    v_turn := null;
    v_deadline := now() + interval '15 seconds';
  else
    v_state := jsonb_build_object('board', (select jsonb_agg(0) from generate_series(1, 42)), 'last', null);
    v_turn := case when random() < 0.5 then ch.from_player else me end;
    v_deadline := now() + interval '25 seconds';
  end if;
  if v_bottle then
    v_state := v_state || jsonb_build_object('bottle', case ch.game
      -- 4 gewinnt: Reihe 4–6 von unten (Zeile 0–2, Zeile 0 ist oben), irgendeine Spalte
      when 'connect4' then jsonb_build_object('cell', floor(random() * 21)::int, 'by', null)
      else jsonb_build_object('by', null) end);
  end if;
  insert into matches (game, p1, p2, turn, turn_deadline, state, ranked)
  values (ch.game, ch.from_player, me, v_turn, v_deadline, v_state,
          private.pair_ranked(ch.from_player, me))
  returning id into v_match;
  -- Schiffe versenken: das Feld der Bierflasche wird erst gewählt, wenn beide Flotten stehen (bs_set_ready)
  if ch.game = 'quiz' then
    v_n := private.quiz_setup(v_match, ch.from_player, me);
    if v_n < 1 then raise exception 'quiz_unavailable'; end if;
    update matches
       set state = state || jsonb_build_object('total', v_n)
                 || case when v_bottle then jsonb_build_object('bottle',
                      jsonb_build_object('qi', floor(random() * v_n)::int, 'by', null))
                    else '{}'::jsonb end
     where id = v_match;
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
  return json_build_object('match', row_to_json(m), 'now', now(),
    'reactions', (select coalesce(json_agg(r order by r.id), '[]'::json) from reactions r
                   where r.match_id = p_match and r.created_at > now() - interval '20 seconds'));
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
  if n = '1' then update private.quiz_rounds set c1 = p_choice, t1 = clock_timestamp() where match_id = p_match and qi = p_qi;
  else            update private.quiz_rounds set c2 = p_choice, t2 = clock_timestamp() where match_id = p_match and qi = p_qi; end if;
  -- Haben beide geantwortet, bleibt die Frage trotzdem stehen (die Zeit läuft weiter): aufgelöst wird,
  -- wenn beide „Weiter“ tippen (quiz_go) oder die Zeit um ist.
  update matches
     set state = state || jsonb_build_object('done' || n, true, 'seq', coalesce((state->>'seq')::int, 0) + 1)
   where id = p_match
  returning * into m;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Hüpf-Rennen: mein Handy hat die Strecke geladen (sind beide so weit, geht der Countdown los)
create or replace function public.jump_ready(p_token uuid, p_match uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'jump' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status = 'active' and m.state->>'phase' = 'wait' then
    n := case when m.p1 = me then '1' else '2' end;
    update matches
       set state = state || jsonb_build_object('ready' || n, true, 'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    if coalesce((m.state->>'ready1')::boolean, false) and coalesce((m.state->>'ready2')::boolean, false) then
      perform private.jump_start(p_match);
    end if;
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Hüpf-Rennen: aktuelle Höhe melden (für den Balken beim Gegner, falls die Live-Verbindung hakt)
create or replace function public.jump_progress(p_token uuid, p_match uuid, p_height numeric)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match for update;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'jump' then raise exception 'unknown_match'; end if;
  if m.status = 'active' and m.state->>'phase' = 'race' and p_height is not null then
    n := case when m.p1 = me then '1' else '2' end;
    update matches
       set state = state || jsonb_build_object('h' || n,
             round(least(greatest(p_height, 0), coalesce((state->>'goal')::numeric, 2100))),
             'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
  end if;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Hüpf-Rennen: Symbol Nr. p_item eingesammelt. Störaktionen gehen an den Gegner – bei einem Eigentor
-- (p_self, das Handy würfelt) an mich selbst. Schild und Mini-Jetpack bleiben bei mir.
drop function if exists public.jump_item(uuid, uuid, int, text);
create or replace function public.jump_item(p_token uuid, p_match uuid, p_item int, p_kind text,
  p_self boolean default false)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text; o text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'jump' then raise exception 'unknown_match'; end if;
  if p_item is null or p_item < 0 or p_item > 50
     or p_kind is null or p_kind not in ('freeze', 'ink', 'swap', 'heavy', 'shield', 'wind', 'dark', 'trap', 'jet') then
    raise exception 'bad_item';
  end if;
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  o := case when n = '1' then '2' else '1' end;
  if m.state->>'phase' = 'race' and not coalesce(m.state->('items' || n), '[]'::jsonb) @> to_jsonb(p_item) then
    update matches
       set state = state || jsonb_build_object(
             'items' || n, coalesce(state->('items' || n), '[]'::jsonb) || to_jsonb(p_item),
             'hits', coalesce(state->'hits', '[]'::jsonb) || case when p_kind in ('shield', 'jet') then '[]'::jsonb
               else jsonb_build_array(jsonb_build_object(
                 'to', case when coalesce(p_self, false) then n::int else o::int end,
                 'k', p_kind, 'id', p_item, 'at', now(), 'self', coalesce(p_self, false))) end,
             'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
  end if;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Hüpf-Rennen: Bierflasche berührt. Wer zuerst kommt, bekommt sie (got = true), beim anderen ist sie weg.
create or replace function public.jump_bottle(p_token uuid, p_match uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n int;
begin
  select * into m from matches where id = p_match for update;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'jump' then raise exception 'unknown_match'; end if;
  n := case when m.p1 = me then 1 else 2 end;
  if m.status = 'active' and m.state->>'phase' = 'race' and jsonb_typeof(m.state->'bottle') = 'object'
     and m.state->'bottle'->>'by' is null and now() >= (m.state->>'start')::timestamptz then
    update matches
       set state = state || jsonb_build_object('bottle', (state->'bottle') || jsonb_build_object('by', n),
                                               'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    perform private.award(me, 1, 'bottle', 'match:' || p_match);
  end if;
  return json_build_object('match', row_to_json(m), 'now', now(),
                           'got', coalesce((m.state->'bottle'->>'by')::int = n, false));
end $$;

-- Hüpf-Rennen: im Ziel! p_ms = eigene Rennzeit in Millisekunden, p_falls = wie oft runtergefallen
-- (für „Ohne Absturz“). Der Server prüft die Zeit grob gegen seine eigene Uhr. Die Meldung des Gegners
-- hat noch 0,5 s (+ Funkverzögerung), um auch anzukommen – dann wird entschieden.
drop function if exists public.jump_finish(uuid, uuid, int);
create or replace function public.jump_finish(p_token uuid, p_match uuid, p_ms int, p_falls int default null)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text; o text; v_el int; v_ms int;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'jump' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  o := case when n = '1' then '2' else '1' end;
  if m.state->>'phase' <> 'race' or m.state->>('f' || n) is not null then
    return json_build_object('match', row_to_json(m), 'now', now());
  end if;
  v_el := floor(extract(epoch from (now() - (m.state->>'start')::timestamptz)) * 1000)::int;
  if v_el < 15000 then raise exception 'too_early'; end if;
  v_ms := case when p_ms between v_el - 3000 and v_el + 1000 then p_ms else v_el end;
  update matches
     set state = state || jsonb_build_object('f' || n, v_ms, 'h' || n, coalesce((state->>'goal')::int, 2100),
                                             'falls' || n, case when p_falls >= 0 then p_falls end,
                                             'seq', coalesce((state->>'seq')::int, 0) + 1),
         turn_deadline = case when m.state->>('f' || o) is null then now() + interval '500 milliseconds'
                              else turn_deadline end
   where id = p_match
  returning * into m;
  if m.state->>('f' || o) is not null then
    perform private.jump_decide(p_match);  -- beide im Ziel -> sofort entscheiden
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Nicklas sucht: mein Handy hat die Karte geladen (sind beide so weit, geht der Countdown los)
create or replace function public.hide_ready(p_token uuid, p_match uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'hide' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status = 'active' and m.state->>'phase' = 'wait' then
    n := case when m.p1 = me then '1' else '2' end;
    update matches
       set state = state || jsonb_build_object('ready' || n, true, 'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    if coalesce((m.state->>'ready1')::boolean, false) and coalesce((m.state->>'ready2')::boolean, false) then
      perform private.hide_start(p_match);
    end if;
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Nicklas sucht: Nicklas hat mich entdeckt, nach p_ms Millisekunden. p_path = meine letzten Schritte
-- (nur für die Zeitlupe am Ende). Eine Zeit früher als jetzt nimmt der Server, später als jetzt nicht.
-- Die Meldung des Gegners hat noch 0,5 s (+ Funkverzögerung), um auch anzukommen – dann wird entschieden.
create or replace function public.hide_found(p_token uuid, p_match uuid, p_ms int, p_path jsonb default null)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text; o text; v_el int; v_ms int;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'hide' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status <> 'active' then
    return json_build_object('match', row_to_json(m), 'now', now(), 'error', 'match_over');
  end if;
  n := case when m.p1 = me then '1' else '2' end;
  o := case when n = '1' then '2' else '1' end;
  if m.state->>'phase' <> 'run' or m.state->>('f' || n) is not null then
    return json_build_object('match', row_to_json(m), 'now', now());
  end if;
  v_el := floor(extract(epoch from (now() - (m.state->>'start')::timestamptz)) * 1000)::int;
  if v_el < 0 then raise exception 'too_early'; end if;
  v_ms := least(greatest(coalesce(p_ms, v_el), 0), v_el + 500, 179999);
  update matches
     set state = state || jsonb_build_object('f' || n, v_ms,
                   'path' || n, case when jsonb_typeof(p_path) = 'array' and jsonb_array_length(p_path) <= 80
                                      and octet_length(p_path::text) <= 6000 then p_path else '[]'::jsonb end,
                   'seq', coalesce((state->>'seq')::int, 0) + 1),
         turn_deadline = case when m.state->>('f' || o) is null then now() + interval '500 milliseconds'
                              else turn_deadline end
   where id = p_match
  returning * into m;
  if m.state->>('f' || o) is not null then
    perform private.hide_decide(p_match);  -- beide entdeckt -> sofort entscheiden
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Nicklas sucht: Truhe Nr. p_chest geöffnet (Inhalt p_kind – die Handys würfeln ihn aus dem seed aus).
-- Wer zuerst kommt, bekommt sie (got = true). Störaktionen gehen an den Gegner, das Rampenlicht an beide.
-- Truhe 0–3 liegt von Anfang an da, danach kommt alle 15 s eine (wie in js/hide-engine.js).
create or replace function public.hide_chest(p_token uuid, p_match uuid, p_chest int, p_kind text)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n int; o int; v_el int; v_got boolean := false;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'hide' then raise exception 'unknown_match'; end if;
  if p_chest is null or p_chest < 0 or p_chest > 20
     or p_kind is null or p_kind not in ('turbo', 'cloak', 'freeze', 'swap', 'fog', 'spot') then
    raise exception 'bad_item';
  end if;
  select * into m from matches where id = p_match for update;
  n := case when m.p1 = me then 1 else 2 end;
  o := 3 - n;
  v_el := floor(extract(epoch from (now() - (m.state->>'start')::timestamptz)) * 1000)::int;
  if m.status = 'active' and m.state->>'phase' = 'run' and m.state->>('f' || n) is null
     and v_el >= (case when p_chest < 4 then 0 else (p_chest - 3) * 15000 end) - 1500
     and not exists (select 1 from jsonb_array_elements(coalesce(m.state->'chests', '[]'::jsonb)) e
                      where (e->>'id')::int = p_chest) then
    v_el := greatest(v_el, 0);
    update matches
       set state = state || jsonb_build_object(
             'chests', coalesce(state->'chests', '[]'::jsonb)
               || jsonb_build_array(jsonb_build_object('id', p_chest, 'by', n, 'k', p_kind, 'at', v_el)),
             'hits', coalesce(state->'hits', '[]'::jsonb) || case
               when p_kind in ('freeze', 'swap', 'fog') then
                 jsonb_build_array(jsonb_build_object('to', o, 'by', n, 'k', p_kind, 'id', p_chest, 'at', v_el))
               when p_kind = 'spot' then
                 jsonb_build_array(jsonb_build_object('to', 0, 'by', n, 'k', p_kind, 'id', p_chest, 'at', v_el))
               else '[]'::jsonb end,
             'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    v_got := true;
  end if;
  return json_build_object('match', row_to_json(m), 'now', now(), 'got', v_got);
end $$;

-- Nicklas sucht: Bierflasche erreicht. Wer zuerst kommt, bekommt sie (got = true), beim anderen ist sie weg.
-- Sie taucht frühestens nach 20 Sekunden auf.
create or replace function public.hide_bottle(p_token uuid, p_match uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n int;
begin
  select * into m from matches where id = p_match for update;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'hide' then raise exception 'unknown_match'; end if;
  n := case when m.p1 = me then 1 else 2 end;
  if m.status = 'active' and m.state->>'phase' = 'run' and jsonb_typeof(m.state->'bottle') = 'object'
     and m.state->'bottle'->>'by' is null and m.state->>('f' || n) is null
     and now() >= (m.state->>'start')::timestamptz + interval '19 seconds' then
    update matches
       set state = state || jsonb_build_object('bottle', (state->'bottle') || jsonb_build_object('by', n),
                                               'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    perform private.award(me, 1, 'bottle', 'match:' || p_match);
  end if;
  return json_build_object('match', row_to_json(m), 'now', now(),
                           'got', coalesce((m.state->'bottle'->>'by')::int = n, false));
end $$;

-- Quiz-Duell: „Los“ (vor Frage 1), „Weiter“ (beide haben geantwortet -> Auflösung) bzw. „Weiter“
-- (nach einer Auflösung -> nächste Frage). Haben beide gedrückt, geht es sofort weiter – sonst nach
-- Ablauf der Zeit. p_qi = aktuelle Frage (-1 vor Frage 1); p_phase = wo der Knopf getippt wurde
-- (kommt der Tipp zu spät an, zählt er nicht für den nächsten Abschnitt).
drop function if exists public.quiz_go(uuid, uuid, int);
create or replace function public.quiz_go(p_token uuid, p_match uuid, p_qi int, p_phase text default null)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; n text;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) or m.game <> 'quiz' then raise exception 'unknown_match'; end if;
  perform private.match_tick(p_match, me, true);
  select * into m from matches where id = p_match for update;
  if m.status = 'active' and coalesce((m.state->>'qi')::int, -1) = p_qi
     and (p_phase is null or p_phase = m.state->>'phase')
     and (m.state->>'phase' in ('intro', 'reveal')
          or (m.state->>'phase' = 'question' and coalesce((m.state->>'done1')::boolean, false)
              and coalesce((m.state->>'done2')::boolean, false))) then
    n := case when m.p1 = me then '1' else '2' end;
    update matches
       set state = state || jsonb_build_object('go' || n, true, 'seq', coalesce((state->>'seq')::int, 0) + 1)
     where id = p_match
    returning * into m;
    if coalesce((m.state->>'go1')::boolean, false) and coalesce((m.state->>'go2')::boolean, false) then
      if m.state->>'phase' = 'question' then perform private.quiz_reveal(p_match);
      else perform private.quiz_advance(p_match);
      end if;
    end if;
  end if;
  select * into m from matches where id = p_match;
  return json_build_object('match', row_to_json(m), 'now', now());
end $$;

-- Stand für die App: Tokens, Admin, laufende Season. Schließt nebenbei abgelaufene Seasons ab.
create or replace function public.app_status(p_token uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token);
begin
  perform private.season_tick();
  return json_build_object(
    'now', now(),
    'tokens', (select coalesce(sum(amount), 0) from token_ledger where player_id = me),
    'is_admin', coalesce((select is_admin from players where id = me), false),
    'season', private.current_season());
end $$;

-- Direkter Vergleich zweier Spieler (Wertungsspiele seit Season 1 bzw. der ganzen Beta)
create or replace function public.h2h(p_a uuid, p_b uuid)
returns json language sql stable security definer set search_path = public, private as $$
  select json_build_object(
    'wins',   count(*) filter (where winner = p_a),
    'draws',  count(*) filter (where is_draw),
    'losses', count(*) filter (where winner = p_b))
  from matches
  where status = 'finished' and ranked and ((p1 = p_a and p2 = p_b) or (p1 = p_b and p2 = p_a))
    and finished_at >= private.epoch();
$$;

-- Eigene PIN ändern (andere Anmeldungen werden dabei abgemeldet)
create or replace function public.change_pin(p_token uuid, p_old text, p_new text)
returns json language plpgsql security definer set search_path = public, private, extensions as $$
declare me uuid := private.player_from_token(p_token); s private.player_secrets;
begin
  if p_new !~ '^[0-9]{4}$' then raise exception 'pin_format'; end if;
  select * into s from private.player_secrets where player_id = me for update;
  if s.locked_until is not null and s.locked_until > now() then raise exception 'locked'; end if;
  if s.pin_hash <> crypt(p_old, s.pin_hash) then
    update private.player_secrets
       set failed_attempts = failed_attempts + 1,
           locked_until = case when failed_attempts + 1 >= 5 then now() + interval '5 minutes' else null end
     where player_id = me;
    if s.failed_attempts + 1 >= 5 then
      update private.player_secrets set failed_attempts = 0 where player_id = me;
    end if;
    return json_build_object('error', 'wrong_pin');
  end if;
  update private.player_secrets
     set pin_hash = crypt(p_new, gen_salt('bf')), failed_attempts = 0, locked_until = null
   where player_id = me;
  delete from private.sessions where player_id = me and token <> p_token;
  return json_build_object('ok', true);
end $$;

-- Eigenen Namen, Emoji und Farbe ändern (jederzeit; dieselben Regeln wie bei der Anmeldung:
-- jeder Name, jedes Emoji und jede Farbe nur einmal). Name- oder Emoji-Wechsel stehen einen Tag lang
-- als Hinweis in der Lobby (Tabelle renames).
create or replace function public.update_profile(p_token uuid, p_name text, p_emoji text, p_color text)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); p players; v_name text := btrim(coalesce(p_name, ''));
        v_emoji text := btrim(coalesce(p_emoji, '')); v_color text := upper(btrim(coalesce(p_color, '')));
begin
  select * into p from players where id = me and deleted_at is null for update;
  if p.id is null then raise exception 'not_logged_in'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 16 then raise exception 'name_length'; end if;
  if v_color !~ '^#[0-9A-F]{6}$' then raise exception 'color_format'; end if;
  if char_length(v_emoji) = 0 or char_length(v_emoji) > 16 then raise exception 'emoji_format'; end if;
  if lower(v_name) = 'ehemaliger spieler'
     or exists (select 1 from players where lower(name) = lower(v_name) and deleted_at is null and id <> me) then
    raise exception 'name_taken';
  end if;
  if exists (select 1 from players where emoji = v_emoji and deleted_at is null and id <> me) then raise exception 'emoji_taken'; end if;
  if exists (select 1 from players where lower(color) = lower(v_color) and deleted_at is null and id <> me) then
    raise exception 'color_taken';
  end if;
  if v_name = p.name and v_emoji = p.emoji and v_color = upper(p.color) then
    return json_build_object('ok', true, 'changed', false);
  end if;
  update players set name = v_name, emoji = v_emoji, color = v_color where id = me;
  if v_name <> p.name or v_emoji <> p.emoji then
    insert into renames (player_id, old_name, old_emoji, new_name, new_emoji)
    values (me, p.name, p.emoji, v_name, v_emoji);
  end if;
  return json_build_object('ok', true, 'changed', true);
end $$;

-- Emoji im Shop kaufen (einmal kaufen, für immer behalten)
create or replace function public.buy_item(p_token uuid, p_item int)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); it shop_items; v_bal int;
begin
  perform pg_advisory_xact_lock(hashtext('buy:' || me::text));
  perform private.season_tick();
  select * into it from shop_items where id = p_item;
  if it.id is null or not it.active or it.kind = 'prize' then raise exception 'not_for_sale'; end if;
  if it.kind = 'season' and it.season is distinct from private.current_season() then raise exception 'sold_out'; end if;
  if it.kind = 'shop' and private.epoch_num() = 0 then raise exception 'not_yet'; end if;
  if exists (select 1 from owned_emojis o join shop_items i on i.id = o.item_id
              where o.player_id = me and (o.item_id = p_item or i.emoji = it.emoji)) then
    raise exception 'already_owned';
  end if;
  select coalesce(sum(amount), 0) into v_bal from token_ledger where player_id = me;
  if v_bal < it.price then raise exception 'not_enough_tokens'; end if;
  insert into owned_emojis (player_id, item_id) values (me, p_item);
  insert into token_ledger (player_id, amount, kind, ref) values (me, -it.price, 'buy', 'item:' || p_item);
  return json_build_object('tokens', v_bal - it.price);
end $$;

-- Emoji im Spiel schicken: höchstens 3 pro Spiel, danach noch 1 auf dem Ergebnis-Bildschirm
create or replace function public.send_reaction(p_token uuid, p_match uuid, p_item int)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.player_from_token(p_token); m matches; it shop_items; v_phase text;
        v_max int; v_used int; r reactions;
begin
  select * into m from matches where id = p_match;
  if m.id is null or (m.p1 <> me and m.p2 <> me) then raise exception 'unknown_match'; end if;
  select i.* into it from shop_items i join owned_emojis o on o.item_id = i.id and o.player_id = me where i.id = p_item;
  if it.id is null then raise exception 'not_owned'; end if;
  v_phase := case when m.status = 'active' then 'game' else 'result' end;
  if v_phase = 'result' and coalesce(m.finished_at, now()) < now() - interval '10 minutes' then raise exception 'too_late'; end if;
  v_max := case when v_phase = 'game' then 3 else 1 end;
  perform pg_advisory_xact_lock(hashtext('react:' || p_match::text || me::text));
  select count(*) into v_used from reactions where match_id = p_match and player_id = me and phase = v_phase;
  if v_used >= v_max then raise exception 'no_reactions_left'; end if;
  insert into reactions (match_id, player_id, emoji, tier, phase)
  values (p_match, me, it.emoji, private.emoji_tier(it.kind, it.price), v_phase)
  returning * into r;
  return json_build_object('reaction', row_to_json(r), 'left', v_max - v_used - 1);
end $$;

-- Kleine Geheimnisse (Easter Eggs, siehe js/eggs.js). Bier gibt es je Geheimnis einmal pro Spieler –
-- in der Beta und ab Season 1 je einmal: wer es als Erstes von allen findet 3, als Zweites 2, danach 1.
-- Das Säbel-Geheimnis ('logo') behält seinen alten Anlass ('epoch:N'), damit frühere Funde mitzählen.
-- 'owl' zählt nur kurz nach Mitternacht (deutsche Zeit).
drop function if exists public.easter_egg(uuid);
create or replace function public.easter_egg(p_token uuid, p_egg text default 'logo')
returns json language plpgsql security definer set search_path = public, private as $$
declare
  me uuid := private.player_from_token(p_token);
  v_ref text; v_n int := 0; v_amt int := 0; v_new boolean := false; v_bal int;
  v_t time := (now() at time zone 'Europe/Berlin')::time;
begin
  if p_egg is null or p_egg not in ('logo', 'prost', 'owl', 'quiz', 'corners', 'world', 'fan') then
    raise exception 'unknown_egg';
  end if;
  perform private.season_tick();
  if p_egg <> 'owl' or v_t >= time '23:58' or v_t < time '00:35' then
    v_ref := case when p_egg = 'logo' then '' else p_egg || ':' end || 'epoch:' || private.epoch_num();
    perform pg_advisory_xact_lock(hashtext('egg:' || v_ref));
    if not exists (select 1 from token_ledger where player_id = me and kind = 'egg' and ref = v_ref) then
      select count(*) into v_n from token_ledger where kind = 'egg' and ref = v_ref;
      v_amt := case v_n when 0 then 3 when 1 then 2 else 1 end;
      v_new := private.award(me, v_amt, 'egg', v_ref);
    end if;
  end if;
  select coalesce(sum(amount), 0) into v_bal from token_ledger where player_id = me;
  return json_build_object('found', v_new, 'amount', case when v_new then v_amt else 0 end,
                           'rank', case when v_new then v_n + 1 end, 'tokens', v_bal);
end $$;

-- ---------------------------------------------------------------------
-- Admin (nur Spieler mit is_admin; Gefährliches zusätzlich mit seiner PIN)
-- ---------------------------------------------------------------------

-- Neue Season starten. Läuft noch eine (außer der Beta), geht das erst nach ihrem Ende.
-- Mit Season 1 endet die Beta: alle fangen bei 0 an (auch in der ewigen Tabelle und bei den Tokens –
-- dafür gibt es das Startgeschenk neu; gekaufte Emojis bleiben).
-- p_items: Season-Emojis als JSON-Liste [{"emoji": "⛄", "price": 3}, …]
create or replace function public.admin_start_season(p_token uuid, p_pin text, p_name text, p_motto text,
  p_color text, p_end date, p_prize text, p_items jsonb)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, p_pin); v_cur seasons; v_num int; v_prize int;
        v_name text := btrim(coalesce(p_name, '')); v_motto text := btrim(coalesce(p_motto, ''));
        v_pe text := btrim(coalesce(p_prize, ''));
        it jsonb; v_e text; v_p int; v_i int := 0; v_seen text[] := '{}';
begin
  perform private.season_tick();
  if char_length(v_name) < 2 or char_length(v_name) > 30 then raise exception 'season_name'; end if;
  if char_length(v_motto) > 80 then raise exception 'season_motto'; end if;
  if p_color is not null and p_color !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'color_format'; end if;
  if p_end is null or p_end <= (now() at time zone 'Europe/Berlin')::date then raise exception 'season_end'; end if;
  if p_end > (now() at time zone 'Europe/Berlin')::date + 400 then raise exception 'season_end'; end if;
  if not private.valid_emoji(v_pe) then raise exception 'emoji_format'; end if;
  if exists (select 1 from shop_items where emoji = v_pe and (active or kind = 'prize')) then
    raise exception 'emoji_exists';
  end if;
  if p_items is not null and jsonb_typeof(p_items) <> 'array' then raise exception 'bad_items'; end if;
  if jsonb_array_length(coalesce(p_items, '[]'::jsonb)) > 6 then raise exception 'bad_items'; end if;
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_e := btrim(it->>'emoji');
    v_p := (it->>'price')::int;
    if not private.valid_emoji(v_e) or v_p is null or v_p < 1 or v_p > 99 then raise exception 'bad_items'; end if;
    if v_e = v_pe or v_e = any(v_seen)
       or exists (select 1 from shop_items where emoji = v_e and (active or kind = 'prize')) then
      raise exception 'emoji_exists';
    end if;
    v_seen := v_seen || v_e;
  end loop;

  select * into v_cur from seasons where closed_at is null order by num desc limit 1;
  if v_cur.num is not null and v_cur.num > 0 then raise exception 'season_running'; end if;
  if v_cur.num = 0 then perform private.close_season(0); end if;
  v_num := coalesce((select max(num) from seasons), 0) + 1;

  insert into shop_items (emoji, price, kind, season, active) values (v_pe, 0, 'prize', v_num, false)
  returning id into v_prize;
  insert into seasons (num, name, motto, color, starts_at, ends_at, trophies, prize_item)
  values (v_num, v_name, v_motto, upper(p_color), now(),
          ((p_end + 1)::timestamp at time zone 'Europe/Berlin'), true, v_prize);
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_i := v_i + 1;
    insert into shop_items (emoji, price, kind, season, sort)
    values (btrim(it->>'emoji'), (it->>'price')::int, 'season', v_num, v_i);
  end loop;
  -- „In die nächste Season mitnehmen“: diese Season-Emojis laufen jetzt in der neuen Season weiter
  update shop_items set season = v_num, carry = false
   where kind = 'season' and carry and active and season is distinct from v_num;

  if v_num = 1 then
    -- Neustart der Tokens: Kontostand auf 0, dann das Startgeschenk
    insert into token_ledger (player_id, amount, kind, ref)
    select b.player_id, -b.balance, 'reset', 'season:1'
      from (select player_id, sum(amount)::int as balance from token_ledger group by player_id) b
     where b.balance <> 0
    on conflict (player_id, kind, ref) do nothing;
    insert into token_ledger (player_id, amount, kind, ref)
    select id, 3, 'starter', 'epoch:1' from players where deleted_at is null
    on conflict (player_id, kind, ref) do nothing;
  end if;
  return json_build_object('season', v_num);
end $$;

-- Name, Motto und Farbe der laufenden Season ändern
create or replace function public.admin_update_season(p_token uuid, p_name text, p_motto text, p_color text)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, null); v_num int := private.current_season();
        v_name text := btrim(coalesce(p_name, '')); v_motto text := btrim(coalesce(p_motto, ''));
begin
  if v_num is null or v_num = 0 then raise exception 'no_season'; end if;
  if char_length(v_name) < 2 or char_length(v_name) > 30 then raise exception 'season_name'; end if;
  if char_length(v_motto) > 80 then raise exception 'season_motto'; end if;
  if p_color is not null and p_color !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'color_format'; end if;
  update seasons set name = v_name, motto = v_motto, color = upper(p_color) where num = v_num;
  return json_build_object('season', v_num);
end $$;

-- Spieler löschen: Spiele gegen ihn bleiben (dort steht dann „Ehemaliger Spieler“),
-- Name, Emoji und Farbe werden wieder frei. Ein laufendes Spiel von ihm wird abgebrochen.
create or replace function public.admin_delete_player(p_token uuid, p_pin text, p_player uuid)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, p_pin);
begin
  if p_player = me then raise exception 'self'; end if;
  if not exists (select 1 from players where id = p_player and deleted_at is null) then raise exception 'unknown_player'; end if;
  update matches set status = 'abandoned', end_reason = 'abandoned', finished_at = now(), turn = null, turn_deadline = null
   where status = 'active' and (p1 = p_player or p2 = p_player);
  update challenges set status = 'cancelled'
   where status = 'pending' and (from_player = p_player or to_player = p_player);
  delete from private.sessions where player_id = p_player;
  delete from private.player_secrets where player_id = p_player;
  delete from owned_emojis where player_id = p_player;
  update players
     set deleted_at = now(), name = 'Ehemaliger Spieler', emoji = '👻', color = '#868E96', is_admin = false
   where id = p_player;
  return json_build_object('ok', true);
end $$;

-- PIN eines Kollegen neu setzen (z. B. vergessen). Er wird überall abgemeldet.
create or replace function public.admin_reset_pin(p_token uuid, p_player uuid, p_new text)
returns json language plpgsql security definer set search_path = public, private, extensions as $$
declare me uuid := private.require_admin(p_token, null);
begin
  if p_player = me then raise exception 'self'; end if;
  if p_new !~ '^[0-9]{4}$' then raise exception 'pin_format'; end if;
  if not exists (select 1 from players where id = p_player and deleted_at is null) then raise exception 'unknown_player'; end if;
  update private.player_secrets
     set pin_hash = crypt(p_new, gen_salt('bf')), failed_attempts = 0, locked_until = null
   where player_id = p_player;
  delete from private.sessions where player_id = p_player;
  return json_build_object('ok', true);
end $$;

-- Ankündigung (Banner in der Lobby) setzen bzw. löschen (p_text leer = löschen)
create or replace function public.admin_announce(p_token uuid, p_text text)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, null); v_text text := btrim(coalesce(p_text, '')); v_id int;
begin
  if char_length(v_text) > 300 then raise exception 'text_length'; end if;
  update announcements set active = false where active;
  if v_text <> '' then
    insert into announcements (text) values (v_text) returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

-- Shop verwalten: Emoji hinzufügen (p_kind 'shop' = immer, 'season' = nur in der laufenden Season)
create or replace function public.admin_add_item(p_token uuid, p_emoji text, p_price int, p_kind text)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, null); v_e text := btrim(coalesce(p_emoji, ''));
        v_season int; v_id int;
begin
  if not private.valid_emoji(v_e) then raise exception 'emoji_format'; end if;
  if p_price is null or p_price < 1 or p_price > 99 then raise exception 'bad_price'; end if;
  if p_kind not in ('shop', 'season') then raise exception 'bad_items'; end if;
  if p_kind = 'season' then
    v_season := private.current_season();
    if v_season is null then raise exception 'no_season'; end if;
  end if;
  if exists (select 1 from shop_items where emoji = v_e and (active or kind = 'prize')) then raise exception 'emoji_exists'; end if;
  -- war es schon einmal im Shop (gleiche Art), wird es wieder angeboten – wer es hat, behält es
  select id into v_id from shop_items
   where emoji = v_e and kind = p_kind and season is not distinct from v_season and not active limit 1;
  if v_id is not null then
    update shop_items set active = true, price = p_price where id = v_id;
  else
    insert into shop_items (emoji, price, kind, season, sort)
    values (v_e, p_price, p_kind, v_season, coalesce((select max(sort) from shop_items), 0) + 1)
    returning id into v_id;
  end if;
  return json_build_object('id', v_id);
end $$;

-- Shop verwalten: Preis ändern bzw. Emoji aus dem Shop nehmen (wer es gekauft hat, behält es)
create or replace function public.admin_update_item(p_token uuid, p_item int, p_price int, p_active boolean)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, null); it shop_items;
begin
  perform private.season_tick();
  select * into it from shop_items where id = p_item;
  if it.id is null or it.kind = 'prize' then raise exception 'unknown_item'; end if;
  if it.kind = 'season' and not exists (select 1 from seasons where num = it.season and closed_at is null) then
    raise exception 'season_closed';
  end if;
  if p_price is not null and (p_price < 1 or p_price > 99) then raise exception 'bad_price'; end if;
  if p_active and not it.active
     and exists (select 1 from shop_items where emoji = it.emoji and id <> it.id and (active or kind = 'prize')) then
    raise exception 'emoji_exists';
  end if;
  update shop_items set price = coalesce(p_price, price), active = coalesce(p_active, active) where id = p_item;
  return json_build_object('id', p_item);
end $$;

-- Shop verwalten: ein Emoji bearbeiten, solange seine Season nicht abgeschlossen ist („Für immer“ immer).
-- Leere Angaben (null) bleiben, wie sie sind.
--   p_emoji  neues Zeichen. Hat es schon jemand gekauft, behält er das alte: das alte Emoji geht aus dem
--            Shop und ein neues mit denselben Angaben kommt hinein (die Antwort nennt dessen id).
--   p_price  1–99 · p_kind 'shop' (für immer) oder 'season' (nur in der laufenden Season)
--   p_carry  Season-Emoji in die nächste Season mitnehmen · p_active raus aus dem Shop / wieder rein
-- Beim Sieger-Emoji der laufenden Season lässt sich nur das Zeichen ändern.
create or replace function public.admin_edit_item(p_token uuid, p_item int, p_emoji text, p_price int,
  p_kind text, p_carry boolean, p_active boolean)
returns json language plpgsql security definer set search_path = public, private as $$
declare me uuid := private.require_admin(p_token, null); it shop_items; v_cur int; v_id int;
        v_e text; v_price int; v_kind text; v_season int; v_carry boolean; v_active boolean;
begin
  perform private.season_tick();
  select * into it from shop_items where id = p_item for update;
  if it.id is null then raise exception 'unknown_item'; end if;
  if it.kind in ('season', 'prize')
     and not exists (select 1 from seasons where num = it.season and closed_at is null) then
    raise exception 'season_closed';
  end if;
  v_cur := private.current_season();
  v_e := coalesce(nullif(btrim(p_emoji), ''), it.emoji);
  if not private.valid_emoji(v_e) then raise exception 'emoji_format'; end if;

  if it.kind = 'prize' then
    if v_e <> it.emoji then
      if exists (select 1 from shop_items where emoji = v_e and id <> it.id and (active or kind = 'prize')) then
        raise exception 'emoji_exists';
      end if;
      update shop_items set emoji = v_e where id = it.id;
    end if;
    return json_build_object('id', it.id);
  end if;

  v_price := coalesce(p_price, it.price);
  if v_price < 1 or v_price > 99 then raise exception 'bad_price'; end if;
  v_kind := coalesce(p_kind, it.kind);
  if v_kind not in ('shop', 'season') then raise exception 'bad_items'; end if;
  if v_kind = 'shop' then
    v_season := null;
  elsif it.kind = 'season' then
    v_season := it.season;
  else
    if v_cur is null then raise exception 'no_season'; end if;
    v_season := v_cur;
  end if;
  v_carry := v_kind = 'season' and coalesce(p_carry, it.carry);
  v_active := coalesce(p_active, it.active);
  if v_active and (v_e <> it.emoji or not it.active)
     and exists (select 1 from shop_items where emoji = v_e and id <> it.id and (active or kind = 'prize')) then
    raise exception 'emoji_exists';
  end if;

  if v_e <> it.emoji and exists (select 1 from owned_emojis where item_id = it.id) then
    -- Käufer behalten das alte Zeichen
    update shop_items set active = false, carry = false where id = it.id;
    insert into shop_items (emoji, price, kind, season, active, sort, carry)
    values (v_e, v_price, v_kind, v_season, v_active, it.sort, v_carry)
    returning id into v_id;
    return json_build_object('id', v_id, 'replaced', it.id);
  end if;
  update shop_items
     set emoji = v_e, price = v_price, kind = v_kind, season = v_season, carry = v_carry, active = v_active
   where id = it.id;
  return json_build_object('id', it.id);
end $$;

grant usage on schema public to anon, authenticated;
grant execute on function
  public.register(text, text, text, text), public.login(uuid, text), public.whoami(uuid),
  public.logout(uuid), public.pair_status(uuid, uuid), public.pair_infos(uuid),
  public.cancel_challenge(uuid, uuid), public.respond_challenge(uuid, uuid, boolean),
  public.check_match(uuid, uuid), public.c4_move(uuid, uuid, int), public.surrender(uuid, uuid),
  public.server_time(), public.bs_place(uuid, uuid, jsonb), public.bs_shoot(uuid, uuid, int),
  public.bs_my_fleet(uuid, uuid), public.quiz_answer(uuid, uuid, int, int),
  public.jump_ready(uuid, uuid), public.jump_progress(uuid, uuid, numeric),
  public.jump_item(uuid, uuid, int, text, boolean), public.jump_finish(uuid, uuid, int, int),
  public.jump_bottle(uuid, uuid),
  public.hide_ready(uuid, uuid), public.hide_found(uuid, uuid, int, jsonb),
  public.hide_chest(uuid, uuid, int, text), public.hide_bottle(uuid, uuid),
  public.send_challenge(uuid, uuid, text, int), public.quiz_go(uuid, uuid, int, text), public.app_status(uuid),
  public.h2h(uuid, uuid), public.change_pin(uuid, text, text), public.buy_item(uuid, int),
  public.send_reaction(uuid, uuid, int), public.easter_egg(uuid, text),
  public.admin_start_season(uuid, text, text, text, text, date, text, jsonb),
  public.admin_update_season(uuid, text, text, text), public.admin_delete_player(uuid, text, uuid),
  public.admin_reset_pin(uuid, uuid, text), public.admin_announce(uuid, text),
  public.admin_add_item(uuid, text, int, text), public.admin_update_item(uuid, int, int, boolean),
  public.admin_edit_item(uuid, int, text, int, text, boolean, boolean),
  public.update_profile(uuid, text, text, text)
to anon, authenticated;

-- Live-Updates für Spiele und Herausforderungen
do $$
begin
  begin alter publication supabase_realtime add table public.matches;    exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.challenges; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.reactions;  exception when duplicate_object then null; end;
end $$;

-- ---------------------------------------------------------------------
-- Daten-Pflege (darf beliebig oft laufen)
-- ---------------------------------------------------------------------
-- Die Beta (Season 0) gibt es immer
insert into public.seasons (num, name, motto, starts_at, trophies)
select 0, 'Beta', 'Season 0 – die Early Birds', coalesce((select min(created_at) from public.players), now()), false
where not exists (select 1 from public.seasons where num = 0);

-- Kennzahlen für Rekorde bei alten Spielen nachtragen
update public.matches set stats = private.match_stats(game, state) where status = 'finished' and stats is null;
-- Solange noch keine richtige Season lief, gehört jedes beendete Spiel zur Beta
update public.matches set season = 0
 where status = 'finished' and season is null and not exists (select 1 from public.seasons where num >= 1);

-- Shop-Startsortiment (nur beim allerersten Mal – danach verwaltet der Admin den Shop in der App)
insert into public.shop_items (emoji, price, kind, season, sort)
select v.e, v.p, v.k, v.s, v.o from (values
  ('🐣', 1, 'season', 0, 1), ('🐛', 3, 'season', 0, 2), ('🥶', 4, 'season', 0, 3), ('🏴‍☠️', 10, 'season', 0, 4),
  ('😝', 3, 'shop', null, 10), ('🥷🏾', 3, 'shop', null, 11), ('🔥', 3, 'shop', null, 12),
  ('😱', 5, 'shop', null, 20), ('🤬', 5, 'shop', null, 21), ('🤫', 5, 'shop', null, 22),
  ('⚔️', 10, 'shop', null, 30), ('🤡', 10, 'shop', null, 31), ('💩', 10, 'shop', null, 32)
) as v(e, p, k, s, o)
where not exists (select 1 from public.shop_items);

-- Startgeschenk für alle und Tokens für Meilensteine (in der Beta auch rückwirkend)
insert into public.token_ledger (player_id, amount, kind, ref)
select id, 3, 'starter', 'epoch:' || private.epoch_num() from public.players where deleted_at is null
on conflict (player_id, kind, ref) do nothing;
select private.sync_tokens(id) from public.players where deleted_at is null;

notify pgrst, 'reload schema';

-- >>> Quiz-Fragen ---------------------------------------------------------
-- Absichtlich unlesbar codiert, damit niemand vorher die Antworten sieht.
-- Inhalt: Base64 von JSON [{id, cat, q, a: [richtig, falsch, falsch, falsch], fact}]
-- Fragen, die hier nicht mehr vorkommen, werden abgeschaltet (nicht gelöscht).
with src as (
  select (x->>'id')::int as id, x->>'cat' as cat, x->>'q' as q, x->>'fact' as fact,
         array(select e from jsonb_array_elements_text(x->'a') with ordinality as t(e, n) order by n) as a
    from jsonb_array_elements(convert_from(decode('
W3siaWQiOjEwMSwiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsIHZvbiBlaW5lciBub3JtYWxlbiBLYWNrd3Vyc3QgaXN0IGVpZ2Vu
dGxpY2ggV2Fzc2VyPyIsImEiOlsiRXR3YSA3NSAlIiwiRXR3YSAyNSAlIiwiRXR3YSA1MCAlIiwiw5xiZXIgOTUgJSDigJMgYWxz
byBmYXN0IFN1cHBlIl0sImZhY3QiOiJEZXIgUmVzdCBiZXN0ZWh0IHZvciBhbGxlbSBhdXMgQmFrdGVyaWVuLCB1bnZlcmRhdWxp
Y2hlbiBCYWxsYXN0c3RvZmZlbiwgRmV0dGVuIHVuZCBhYmdlc3RvcmJlbmVuIFplbGxlbi4ifSx7ImlkIjoxMDIsImNhdCI6Imts
byIsInEiOiJXb2hlciBrb21tdCBkaWUgYnJhdW5lIEZhcmJlIHZvbiBLYWNrZT8iLCJhIjpbIlZvbiBhYmdlYmF1dGVtIEJsdXRm
YXJic3RvZmYiLCJWb24gRWlzZW4gYXVzIGRlciBOYWhydW5nIiwiVm9uIE1lbGFuaW4gYXVzIGRlciBEYXJtd2FuZCIsIlZvbiBL
YWZmZWUsIEtha2FvICYgQ28uIl0sImZhY3QiOiJBbHRlIHJvdGUgQmx1dGvDtnJwZXJjaGVuIHdlcmRlbiB6dSBCaWxpcnViaW4g
YWJnZWJhdXQsIGRhcyDDvGJlciBkaWUgR2FsbGUgaW4gZGVuIERhcm0gZ2VsYW5ndC4gQmFrdGVyaWVuIG1hY2hlbiBkYXJhdXMg
U3RlcmNvYmlsaW4g4oCTIHVuZCBkYXMgZsOkcmJ0IGJyYXVuLiJ9LHsiaWQiOjEwMywiY2F0Ijoia2xvIiwicSI6IkRpZSDigJ5C
cmlzdG9sLVN0dWhsZm9ybWVuLVNrYWxh4oCcIHNvcnRpZXJ0IEthY2tlIG5hY2ggQXVzc2VoZW4uIFdpZSB2aWVsZSBUeXBlbiBn
aWJ0IGVzPyIsImEiOlsiNyIsIjMiLCIxMiIsIkdlbmF1IDEg4oCTIFd1cnN0IGlzdCBXdXJzdCJdLCJmYWN0IjoiVm9uIFR5cCAx
IChlaW56ZWxuZSBoYXJ0ZSBLw7xnZWxjaGVuLCB3aWUgTsO8c3NlKSBiaXMgVHlwIDcgKGdhbnogZmzDvHNzaWcpLiBBbHMgaWRl
YWwgZ2VsdGVuIFR5cCAzIHVuZCA0IOKAkyB3dXJzdGbDtnJtaWcgdW5kIGVoZXIgZ2xhdHQuIn0seyJpZCI6MTA0LCJjYXQiOiJr
bG8iLCJxIjoiV2llIG9mdCBwdXBzdCBlaW4gZ2VzdW5kZXIgTWVuc2NoIGltIFNjaG5pdHQgcHJvIFRhZz8iLCJhIjpbIkV0d2Eg
MTAtIGJpcyAyMC1tYWwiLCJFdHdhIDEtIGJpcyAyLW1hbCIsIkV0d2EgNTAtIGJpcyA2MC1tYWwiLCJOaWUg4oCTIGRhcyB3YXIg
aW1tZXIgZGVyIEh1bmQiXSwiZmFjdCI6IkRhYmVpIGtvbW10IGV0d2EgZWluIGhhbGJlciBiaXMgZWluIGdhbnplciBMaXRlciBH
YXMgenVzYW1tZW4g4oCTIGdhbnogbm9ybWFsIHVuZCBnZXN1bmQuIn0seyJpZCI6MTA1LCJjYXQiOiJrbG8iLCJxIjoiV2VsY2hl
cyBHYXMgc29yZ3QgZGFmw7xyLCBkYXNzIFB1cHNlIHN0aW5rZW4/IiwiYSI6WyJTY2h3ZWZlbGdhc2UiLCJNZXRoYW4iLCJLb2hs
ZW5kaW94aWQiLCJMYWNoZ2FzIOKAkyBkYXJ1bSBsYWNodCBtYW4gamEiXSwiZmFjdCI6IkRlciBHcm/Dn3RlaWwgZWluZXMgUHVw
c2VzIGlzdCBnZXJ1Y2hsb3M6IFN0aWNrc3RvZmYsIFdhc3NlcnN0b2ZmLCBLb2hsZW5kaW94aWQgdW5kIGJlaSBtYW5jaGVuIE1l
bnNjaGVuIE1ldGhhbi4gRGVuIEdlc3RhbmsgbWFjaGVuIHdpbnppZ2UgTWVuZ2VuIFNjaHdlZmVsdmVyYmluZHVuZ2VuLiJ9LHsi
aWQiOjEwNiwiY2F0Ijoia2xvIiwicSI6IldhcnVtIHJpZWNodCBQaXBpIG5hY2ggZGVtIFNwYXJnZWxlc3NlbiBvZnQgc3RyZW5n
PyIsImEiOlsiRWluIEluaGFsdHNzdG9mZiB3aXJkIHp1IFNjaHdlZmVsc3RvZmZlbiIsIlNwYXJnZWwgZW50aMOkbHQgQW1tb25p
YWsiLCJTcGFyZ2VsIHJlaXp0IGRpZSBCbGFzZSIsIldlZ2VuIGRlciBTYXVjZSBob2xsYW5kYWlzZSJdLCJmYWN0IjoiRGllIEFz
cGFyYWd1c2luc8OkdXJlIGltIFNwYXJnZWwgd2lyZCB6dSBmbMO8Y2h0aWdlbiBTY2h3ZWZlbHZlcmJpbmR1bmdlbiBhYmdlYmF1
dC4gSW4gZWluZXIgZ3Jvw59lbiBTdHVkaWUgKDIwMTYpIGtvbm50ZW4gYWJlciBydW5kIDYwIFByb3plbnQgZGVyIFRlaWxuZWht
ZXIgZGVuIEdlcnVjaCBnYXIgbmljaHQgd2Focm5laG1lbi4ifSx7ImlkIjoxMDcsImNhdCI6ImtsbyIsInEiOiJXaWUgaGVpw590
IGVzLCB3ZW5uIGFtIFBpc3NvaXIgbmljaHRzIG1laHIga29tbXQsIHNvYmFsZCBlaW5lciBkYW5lYmVuc3RlaHQ/IiwiYSI6WyJQ
YXJ1cmVzaXMiLCJFbnVyZXNpcyIsIlBpc3NvaXItUGFuaWstU3luZHJvbSIsIkR5c3VyaWUiXSwiZmFjdCI6IkF1Y2gg4oCec2No
w7xjaHRlcm5lIEJsYXNl4oCcIGdlbmFubnQ7IHNpZSBnaWx0IGFscyBGb3JtIGRlciBzb3ppYWxlbiBBbmdzdC4gRW51cmVzaXMg
aGVpw590IMO8YnJpZ2VucyBCZXR0bsOkc3NlbiwgRHlzdXJpZSBTY2htZXJ6ZW4gYmVpbSBQaW5rZWxuLiJ9LHsiaWQiOjEwOSwi
Y2F0Ijoia2xvIiwicSI6IldpZSBoZWnDn3QgZGFzIEVzc2VuIHZvbiBQb3BlbG4gaW4gZGVyIEZhY2hzcHJhY2hlPyIsImEiOlsi
TXVrb3BoYWdpZSIsIktvcHJvcGhhZ2llIiwiUmhpbm90aWxsZXhvbWFuaWUiLCJQb3BlbG9waGlsaWUiXSwiZmFjdCI6IktvcHJv
cGhhZ2llIGlzdCBkYXMgRXNzZW4gdm9uIEtvdCwgUmhpbm90aWxsZXhvbWFuaWUgZGFzIHp3YW5naGFmdGUgTmFzZWJvaHJlbi4g
UG9wZWwgYmVzdGVoZW4gdm9yIGFsbGVtIGF1cyBnZXRyb2NrbmV0ZW0gU2NobGVpbSwgU3RhdWIgdW5kIEtlaW1lbi4ifSx7Imlk
IjoxMTMsImNhdCI6ImtsbyIsInEiOiJXZWxjaGVyIGlzdCBkZXIgZ3LDtsOfdGUgTXVza2VsIGRlcyBNZW5zY2hlbj8iLCJhIjpb
IkRlciBIaW50ZXJuIiwiRGVyIEJpemVwcyIsIkRpZSBadW5nZSIsIkRlciBCaWVyYmF1Y2giXSwiZmFjdCI6IkdlbWVpbnQgaXN0
IGRlciBncm/Dn2UgR2Vzw6TDn211c2tlbDogRXIgaMOkbHQgdW5zIGF1ZnJlY2h0IHVuZCBoaWxmdCBiZWltIEdlaGVuLCBUcmVw
cGVuc3RlaWdlbiB1bmQgQXVmc3RlaGVuLiBEZXIgQmllcmJhdWNoIGlzdCDDvGJyaWdlbnMga2VpbiBNdXNrZWwsIHNvbmRlcm4g
dm9yIGFsbGVtIEZldHQuIn0seyJpZCI6MTE2LCJjYXQiOiJrbG8iLCJxIjoiV2llIHJpZWNodCBmcmlzY2hlciBTY2h3ZWnDnz8i
LCJhIjpbIk5hY2ggbmljaHRzIiwiTmFjaCBad2llYmVsbiIsIk5hY2ggRXNzaWciLCJOYWNoIGRlbSBEw7ZuZXIgdm9uIGdlc3Rl
cm4iXSwiZmFjdCI6IkRlciB0eXBpc2NoZSBTY2h3ZWnDn2dlcnVjaCBlbnRzdGVodCBlcnN0LCB3ZW5uIEJha3RlcmllbiBhdWYg
ZGVyIEhhdXQgYmVzdGltbXRlIEJlc3RhbmR0ZWlsZSB6ZXJzZXR6ZW4g4oCTIHZvciBhbGxlbSB1bnRlciBkZW4gQWNoc2Vsbi4i
fSx7ImlkIjoxMTgsImNhdCI6ImtsbyIsInEiOiJXYXMgcGFzc2llcnQgbWl0IHZlcnNjaGx1Y2t0ZW0gS2F1Z3VtbWk/IiwiYSI6
WyJFciBrb21tdCBub3JtYWwgaGludGVuIHJhdXMiLCJFciBibGVpYnQgNyBKYWhyZSBsYW5nIGltIE1hZ2VuIGtsZWJlbiIsIkVy
IGzDtnN0IHNpY2ggaW4gTWFnZW5zw6R1cmUgYXVmIiwiRXIga2xlYnQgZGVuIERhcm0genUiXSwiZmFjdCI6IkthdWd1bW1pIHdp
cmQgendhciBuaWNodCB2ZXJkYXV0LCB3YW5kZXJ0IGFiZXIgZWluZmFjaCBkdXJjaCBkZW4gRGFybS4gTnVyIHNlaHIgZ3Jvw59l
IE1lbmdlbiBhdWYgZWlubWFsIGvDtm5uZW4genVtIFByb2JsZW0gd2VyZGVuLiJ9LHsiaWQiOjExOSwiY2F0Ijoia2xvIiwicSI6
IldpZSBsYW5nZSBicmF1Y2h0IEVzc2VuIHVuZ2Vmw6RociB2b20gTXVuZCBiaXMgenVtIEtsbz8iLCJhIjpbIjEgYmlzIDMgVGFn
ZSIsIkV0d2EgMiBTdHVuZGVuIiwiRXR3YSAzMCBNaW51dGVuIOKAkyBFeHByZXNzenVnIiwiRXR3YSAyIFdvY2hlbiJdLCJmYWN0
IjoiRGllIG1laXN0ZSBaZWl0IHZlcmJyaW5ndCBkZXIgTmFocnVuZ3NicmVpIGltIERpY2tkYXJtLiBXaWUgbGFuZ2UgZXMgZ2Vu
YXUgZGF1ZXJ0LCBpc3Qgdm9uIE1lbnNjaCB6dSBNZW5zY2ggc2VociB2ZXJzY2hpZWRlbi4ifSx7ImlkIjoxMjAsImNhdCI6Imts
byIsInEiOiJXYXJ1bSBmaW5kZXQgbWFuIE1haXNrw7ZybmVyIG9mdCBmYXN0IGhlaWwgaW4gZGVyIEtsb3NjaMO8c3NlbCB3aWVk
ZXI/IiwiYSI6WyJJaHJlIEjDvGxsZSBpc3QgdW52ZXJkYXVsaWNoIiwiTWFpcyBlbnRow6RsdCBrZWluZSBOw6RocnN0b2ZmZSIs
IlNpZSBzaW5kIG1pdCBXYWNocyDDvGJlcnpvZ2VuIiwiTWFnZW5zw6R1cmUgbMO2c3QgbmljaHRzIEdlbGJlcyJdLCJmYWN0Ijoi
RGllIEjDvGxsZSBiZXN0ZWh0IGF1cyBaZWxsdWxvc2UsIGRpZSB3aXIgbmljaHQgdmVyZGF1ZW4ga8O2bm5lbi4gRGFzIElubmVy
ZSB3aXJkIGFiZXIgdmVyd2VydGV0IOKAkyB3YXMgbWFuIHNpZWh0LCBpc3Qgb2Z0IG51ciBkaWUgbGVlcmUgSMO8bGxlLiJ9LHsi
aWQiOjEyMSwiY2F0Ijoia2xvIiwicSI6Ik5hY2ggd2VsY2hlbSBHZW3DvHNlIGthbm4gUGlwaSBoYXJtbG9zIHJvdCB3ZXJkZW4/
IiwiYSI6WyJSb3RlIEJldGUiLCJSb3Rrb2hsIiwiVG9tYXRlbiIsIlJhZGllc2NoZW4iXSwiZmFjdCI6IkRhcyBuZW5udCBtYW4g
QmVldHVyaWUuIFNpZSBiZXRyaWZmdCBldHdhIDEwIGJpcyAxNCBQcm96ZW50IGRlciBNZW5zY2hlbiB1bmQgdHJpdHQgYmVpIEVp
c2VubWFuZ2VsIGjDpHVmaWdlciBhdWYuIn0seyJpZCI6MTIyLCJjYXQiOiJrbG8iLCJxIjoiV29nZWdlbiBoaWxmdCBlaW5lIOKA
nlN0dWhsdHJhbnNwbGFudGF0aW9u4oCcIOKAkyBhbHNvIEthY2tlIHZvbiBlaW5lbSBnZXN1bmRlbiBTcGVuZGVyIOKAkyBuYWNo
d2Vpc2xpY2g/IiwiYSI6WyJHZWdlbiBoYXJ0bsOkY2tpZ2UgRGFybWluZmVrdGlvbmVuIiwiR2VnZW4gSGFhcmF1c2ZhbGwiLCJH
ZWdlbiBMaWViZXNrdW1tZXIgbmFjaCBkZXIgVHJlbm51bmciLCJHZWdlbiBTY2huYXJjaGVuIl0sImZhY3QiOiJCZWkgd2llZGVy
a2VocmVuZGVuIEluZmVrdGlvbmVuIG1pdCBkZW0gQmFrdGVyaXVtIENsb3N0cmlkaW9pZGVzIGRpZmZpY2lsZSB3aXJkIGRpZSBE
YXJtZmxvcmEgZWluZXMgR2VzdW5kZW4gw7xiZXJ0cmFnZW4g4oCTIG1pdCBIZWlsdW5nc3JhdGVuIHZvbiBvZnQgODAgYmlzIDkw
IFByb3plbnQuIn0seyJpZCI6MTIzLCJjYXQiOiJrbG8iLCJxIjoiV2llIHZpZWxlIEJha3RlcmllbiBmYW5kIGVpbmUgU3R1ZGll
IGRlciBVbmkgQXJpem9uYSBhdWYgQsO8cm8tU2NocmVpYnRpc2NoZW4g4oCTIHZlcmdsaWNoZW4gbWl0IGVpbmVyIEtsb2JyaWxs
ZT8iLCJhIjpbIlJ1bmQgNDAwLW1hbCBzbyB2aWVsZSIsIkhhbGIgc28gdmllbGUiLCJSdW5kIDQtbWFsIHNvIHZpZWxlIiwiS2Vp
bmUg4oCTIEthZmZlZSBkZXNpbmZpemllcnQiXSwiZmFjdCI6Iktsb2JyaWxsZW4gd2VyZGVuIG9mdCBnZXB1dHp0LCBTY2hyZWli
dGlzY2hlIGthdW0g4oCTIG9id29obCBkb3J0IGdlZ2Vzc2VuLCBnZXRpcHB0IHVuZCB0ZWxlZm9uaWVydCB3aXJkLiBHdXRlbiBB
cHBldGl0IGJlaW0gbsOkY2hzdGVuIFBhdXNlbmJyb3QhIn0seyJpZCI6MTI1LCJjYXQiOiJrbG8iLCJxIjoiV29taXQgd2lzY2h0
ZW4gc2ljaCBkaWUgUsO2bWVyIGF1ZiDDtmZmZW50bGljaGVuIExhdHJpbmVuIHZlcm11dGxpY2ggYWI/IiwiYSI6WyJNaXQgZWlu
ZW0gU2Nod2FtbSBhbSBTdG9jayIsIk1pdCBQYXB5cnVzIiwiTWl0IFNlaWRlbnTDvGNoZXJuIiwiTWl0IGRlciBUb2dhIHZvbSBO
YWNoYmFybiJdLCJmYWN0IjoiRGVyIOKAnlRlcnNvcml1beKAnCBnZW5hbm50ZSBTY2h3YW1tIHd1cmRlIHdvaGwgaW4gV2Fzc2Vy
IG9kZXIgRXNzaWcgYXVzZ2VzcMO8bHQg4oCTIHVuZCB2b24gYWxsZW4gYmVudXR6dC4gS2xvcGFwaWVyIGdhYiBlcyB6dWVyc3Qg
aW4gQ2hpbmEuIn0seyJpZCI6MTI2LCJjYXQiOiJrbG8iLCJxIjoiS2Fpc2VyIFZlc3Bhc2lhbiBmw7xocnRlIGltIGFsdGVuIFJv
bSBlaW5lIFN0ZXVlciBlaW4g4oCTIHdvcmF1Zj8iLCJhIjpbIkF1ZiBVcmluIiwiQXVmIFB1cHNlIiwiQXVmIELDpHJ0ZSIsIkF1
ZiBGZW5zdGVyIl0sImZhY3QiOiJHZXJiZXIgdW5kIFfDpHNjaGVyIGJyYXVjaHRlbiBVcmluIHdlZ2VuIGRlcyBBbW1vbmlha3Mu
IFZvbiBWZXNwYXNpYW4gc3RhbW10IGFuZ2VibGljaCBkZXIgU3BydWNoIOKAnlBlY3VuaWEgbm9uIG9sZXTigJwg4oCTIEdlbGQg
c3Rpbmt0IG5pY2h0LiJ9LHsiaWQiOjMwMSwiY2F0Ijoia2xvIiwicSI6IldpZSBvZnQgZ2VodCBlaW4gRmF1bHRpZXIgdW5nZWbD
pGhyIGF1ZnMgS2xvPyIsImEiOlsiRXR3YSBlaW5tYWwgcHJvIFdvY2hlIiwiWmVobm1hbCBhbSBUYWciLCJFaW5tYWwgaW0gTW9u
YXQiLCJHYXIgbmljaHQg4oCTIHp1IGZhdWwiXSwiZmFjdCI6IkRhZsO8ciBrbGV0dGVydCBkYXMgRHJlaWZpbmdlcmZhdWx0aWVy
IG1laXN0IGV4dHJhIHZvbSBCYXVtIGhlcnVudGVyIOKAkyBlaW4gZ2Vmw6RocmxpY2hlciBBdXNmbHVnLCBkZW5uIGFtIEJvZGVu
IGlzdCBlcyBSYXVidGllcmVuIGZhc3Qgc2NodXR6bG9zIGF1c2dlbGllZmVydC4ifSx7ImlkIjozMDIsImNhdCI6ImtsbyIsInEi
OiJXZWxjaGUgRm9ybSBoYXQgZGllIEthY2tlIHZvbiBXb21iYXRzPyIsImEiOlsiV8O8cmZlbGbDtnJtaWciLCJLdWdlbHJ1bmQi
LCJTdGVybmbDtnJtaWciLCJIZXJ6Y2hlbmbDtnJtaWciXSwiZmFjdCI6IlVudGVyc2NoaWVkbGljaCBkZWhuYmFyZSBBYnNjaG5p
dHRlIGltIERhcm0gZm9ybWVuIGRpZSBXw7xyZmVsLiBEaWUgRm9yc2NodW5nIGRhenUgYmVrYW0gMjAxOSBkZW4gSWctTm9iZWxw
cmVpcyDigJMgZWluZW4gUHJlaXMgZsO8ciBXaXNzZW5zY2hhZnQsIGRpZSBlcnN0IHp1bSBMYWNoZW4gdW5kIGRhbm4genVtIE5h
Y2hkZW5rZW4gYnJpbmd0LiJ9LHsiaWQiOjMwMywiY2F0Ijoia2xvIiwicSI6IldpZSB2ZXJzdMOkbmRpZ2VuIHNpY2ggSGVyaW5n
ZSB2ZXJtdXRsaWNoPyIsImEiOlsiTWl0IFB1cHNnZXLDpHVzY2hlbiIsIk1pdCBGYXJid2VjaHNlbG4iLCJNaXQgU3Ryb21zdMO2
w59lbiIsIk1pdCBHZXNhbmcgd2llIFdhbGUiXSwiZmFjdCI6IlNpZSBsYXNzZW4gTHVmdCBhdXMgZGVtIEhpbnRlcnRlaWwgZW50
d2VpY2hlbiB1bmQgZXJ6ZXVnZW4gc28gS25hdHRlcmdlcsOkdXNjaGUuIEZvcnNjaGVyIG5hbm50ZW4gc2llIOKAnkZhc3QgUmVw
ZXRpdGl2ZSBUaWNrc+KAnCDigJMga3VyeiBGUlQuIERhZsO8ciBnYWIgZXMgMjAwNCBkZW4gSWctTm9iZWxwcmVpcy4ifSx7Imlk
IjozMzIsImNhdCI6ImtsbyIsInEiOiJXYXMgbWFjaGVuIG3DpG5ubGljaGUgRmx1c3NwZmVyZGUgbWl0IGlocmVyIEthY2tlPyIs
ImEiOlsiU2llIHZlcnRlaWxlbiBzaWUgbWl0IGRlbSBTY2h3YW56IiwiU2llIHZlcmdyYWJlbiBzaWUiLCJTaWUgZnJlc3NlbiBz
aWUiLCJTaWUgYmF1ZW4gZGFtaXQgTmVzdGVyIl0sImZhY3QiOiJCZWltIEtvdGVuIHdlZGVsbiBzaWUgbWl0IGRlbSBTY2h3YW56
IHdpZSBtaXQgZWluZW0gUHJvcGVsbGVyIHVuZCB2ZXJ0ZWlsZW4gYWxsZXMgaW0gVW1rcmVpcyDigJMgc28gbWFya2llcmVuIHNp
ZSBpaHIgUmV2aWVyLiBCbG/DnyBuaWNodCBkYW5lYmVuc3RlaGVuISJ9LHsiaWQiOjMzMywiY2F0Ijoia2xvIiwicSI6IldvIHZl
cmJyaW5ndCBkZXIgUGVybGZpc2NoIGdlcm4gZGVuIFRhZz8iLCJhIjpbIkltIEhpbnRlcm4gZWluZXIgU2VlZ3Vya2UiLCJJbSBN
YXVsIGVpbmVzIEhhaXMiLCJJbSBCYXVjaCBlaW5lcyBXYWxzIiwiVW50ZXIgU2Vlcm9zZW4iXSwiZmFjdCI6IkRlciBzY2hsYW5r
ZSBGaXNjaCBzY2hsw7xwZnQgbWl0IGRlbSBTY2h3YW56IHZvcmFuIGluIGRlbiBBZnRlciBkZXIgU2VlZ3Vya2UgdW5kIGtvbW10
IG5hY2h0cyB6dW0gRnJlc3NlbiBoZXJhdXMuIn0seyJpZCI6MzM0LCJjYXQiOiJrbG8iLCJxIjoiV2llIGF0bWV0IGRpZSBhdXN0
cmFsaXNjaGUgRml0enJveS1TY2hpbGRrcsO2dGUgdW50ZXIgV2Fzc2VyPyIsImEiOlsiw5xiZXIgaWhyZW4gSGludGVybiIsIsOc
YmVyIGRpZSBIYXV0IGFtIFBhbnplciIsIsOcYmVyIEtpZW1lbiBhbSBIYWxzIiwiw5xiZXIgZGllIE9ocmVuIl0sImZhY3QiOiLD
nGJlciBkaWUgS2xvYWtlIG5pbW10IHNpZSBTYXVlcnN0b2ZmIGF1cyBkZW0gV2Fzc2VyIGF1ZiB1bmQga2FubiBzbyBzZWhyIGxh
bmdlIGFidGF1Y2hlbi4ifSx7ImlkIjoxMzUsImNhdCI6ImtsbyIsInEiOiJXZXNzZW4gUHVwc2Ugc3RpbmtlbiBsYXV0IGVpbmVy
IFVTLVN0dWRpZSBtaXQgUmllY2gtVGVzdGVybiBzdMOkcmtlcj8iLCJhIjpbIkRpZSB2b24gRnJhdWVuIiwiRGllIHZvbiBNw6Ru
bmVybiIsIkJlaWRlIGdsZWljaCIsIkRpZSB2b20gQ2hlZiJdLCJmYWN0IjoiSW4gZGVuIFB1cHNlbiBkZXIgRnJhdWVuIHN0ZWNr
dGUgbWVociBTY2h3ZWZlbHdhc3NlcnN0b2ZmLCB1bmQgZGllIFJpZWNoLVRlc3RlciBmYW5kZW4gc2llIHNjaGxpbW1lci4gTcOk
bm5lciBwdXBzdGVuIGRhZsO8ciBtZWhyIE1lbmdlIChTdHVkaWUgdm9uIDE5OTgpLiJ9LHsiaWQiOjEzNiwiY2F0Ijoia2xvIiwi
cSI6IldpZSB2aWVsIHNjaG5lbGxlciBnZWh0IGRhcyBncm/Dn2UgR2VzY2jDpGZ0IGxhdXQgZWluZXIgU3R1ZGllIGluIGRlciBI
b2NrZSBzdGF0dCBhdWYgZGVtIFNpdHprbG8/IiwiYSI6WyJHdXQgZG9wcGVsdCBzbyBzY2huZWxsIiwiR2FyIG5pY2h0IOKAkyBu
dXIgdW5iZXF1ZW1lciIsIkV0d2EgMTAgJSBzY2huZWxsZXIiLCJaZWhubWFsIHNvIHNjaG5lbGwg4oCTIFR1cmJvLU1vZHVzIl0s
ImZhY3QiOiJJbiBlaW5lciBrbGVpbmVuIGlzcmFlbGlzY2hlbiBTdHVkaWUgKDIwMDMpIGRhdWVydGUgZXMgaW0gSG9ja2VuIHJ1
bmQgNTEgU2VrdW5kZW4sIGF1ZiBkZW0gbm9ybWFsZW4gS2xvIHJ1bmQgMTMwLiBJbiBkZXIgSG9ja2UgaXN0IGRlciBEYXJtYXVz
Z2FuZyBnZXJhZGVyLiJ9LHsiaWQiOjEzNywiY2F0Ijoia2xvIiwicSI6IldhcyBlcmjDtmh0ZSBsYXV0IGVpbmVyIFVTLVN0dWRp
ZSAoMjAyNSkgZGFzIFJpc2lrbyBmw7xyIEjDpG1vcnJob2lkZW4gdW0gcnVuZCA0NiBQcm96ZW50PyIsImEiOlsiRGFzIEhhbmR5
IG1pdCBhdWZzIEtsbyBuZWhtZW4iLCJadSB3ZWljaGVzIEtsb3BhcGllciIsIkthbHRlIEtsb2JyaWxsZW4iLCJTY2hhcmZlcyBF
c3NlbiJdLCJmYWN0IjoiV2VyIGFtIEhhbmR5IGhpbmcsIHNhw58gZGV1dGxpY2ggbMOkbmdlciBhdWYgZGVtIEtsbyDigJMgZGFz
IGJlbGFzdGV0IGRpZSBHZWbDpMOfZSBhbSBQby4gUnVuZCB6d2VpIERyaXR0ZWwgZGVyIDEyNSBCZWZyYWd0ZW4gbmFobWVuIGRh
cyBIYW5keSBtaXQuIn0seyJpZCI6MTM4LCJjYXQiOiJrbG8iLCJxIjoiV2llIHZpZWwgS2Fja2UgcHJvZHV6aWVydCBlaW4gTWVu
c2NoIHVuZ2Vmw6RociBwcm8gSmFocj8iLCJhIjpbIlJ1bmQgNTAga2ciLCJSdW5kIDUga2ciLCJSdW5kIDUwMCBrZyIsIlNvIHZp
ZWwsIHdpZSBlaW4gS2xlaW53YWdlbiB3aWVndCJdLCJmYWN0IjoiTGF1dCBlaW5lciBncm/Dn2VuIEF1c3dlcnR1bmcgKDIwMTUp
IHNpbmQgZXMgaW0gTWl0dGVsIHJ1bmQgMTI4IEdyYW1tIHBybyBUYWcg4oCTIGF1ZnMgSmFociBnZXJlY2huZXQgYWxzbyBrbmFw
cCA1MCBLaWxvLiJ9LHsiaWQiOjEzOSwiY2F0Ijoia2xvIiwicSI6IlB1cHN0IG1hbiBlaWdlbnRsaWNoIGF1Y2ggaW0gU2NobGFm
PyIsImEiOlsiSmEsIGdhbnogbm9ybWFsIiwiTmVpbiwgZGVyIFNjaGxpZcOfbXVza2VsIGlzdCBkaWNodCIsIk51ciBiZWkgVm9s
bG1vbmQiLCJOdXIgTcOkbm5lciJdLCJmYWN0IjoiSW0gU2NobGFmIGVudHNwYW5udCBzaWNoIGRlciBTY2hsaWXDn211c2tlbCBl
dHdhcywgdW5kIEdhcyBlbnR3ZWljaHQg4oCTIG1laXN0LCBvaG5lIGRhc3MgbWFuIGVzIHNlbGJzdCBtZXJrdC4ifSx7ImlkIjox
NDAsImNhdCI6ImtsbyIsInEiOiJXYXMgcGFzc2llcnQgbWl0IGVpbmVtIFB1cHMsIGRlbiBtYW4gbGFuZ2UgdW50ZXJkcsO8Y2t0
PyIsImEiOlsiRWluIFRlaWwgd2lyZCDDvGJlciBkaWUgTHVuZ2UgYXVzZ2VhdG1ldCIsIkVyIGtvbW10IHNww6R0ZXIgZG9wcGVs
dCBzbyBsYXV0IiwiRXIgd2FuZGVydCBpbiBkZW4gS29wZiIsIkVyIHdpcmQgenUgQmF1Y2hmZXR0Il0sImZhY3QiOiJEYXJtZ2Fz
ZSB3aWUgV2Fzc2Vyc3RvZmYgZ2VoZW4gdGVpbHdlaXNlIGlucyBCbHV0IMO8YmVyIHVuZCB3ZXJkZW4gw7xiZXIgZGllIEx1bmdl
IGF1c2dlYXRtZXQg4oCTIGRhcmF1ZiBiZXJ1aHQgc29nYXIgZWluIEF0ZW10ZXN0IGJlaW0gQXJ6dC4gRGVyIFJlc3Qgd2FydGV0
IGF1ZiBkaWUgbsOkY2hzdGUgR2VsZWdlbmhlaXQuIn0seyJpZCI6MTQxLCJjYXQiOiJrbG8iLCJxIjoiV2llIGdlYmVuIEvDvGhl
IGRhcyBtZWlzdGUga2xpbWFzY2jDpGRsaWNoZSBNZXRoYW4gYWI/IiwiYSI6WyJEdXJjaCBSw7xscHNlbiIsIkR1cmNoIFB1cHNl
biIsIsOcYmVyIGlocmUgRmxhZGVuIiwiQmVpbSBNdWhlbiJdLCJmYWN0IjoiRGFzIE1ldGhhbiBlbnRzdGVodCB2b3IgYWxsZW0g
aW0gUGFuc2VuIHVuZCBrb21tdCBncsO2w590ZW50ZWlscyB2b3JuZSByYXVzLiBEaWUgYmVyw7xobXRlbiBLdWgtUHVwc2Ugc3Bp
ZWxlbiBudXIgZWluZSBrbGVpbmUgUm9sbGUuIn0seyJpZCI6MTQyLCJjYXQiOiJrbG8iLCJxIjoiV2llIGxhbmdlIHBpbmtlbG4g
ZmFzdCBhbGxlIFPDpHVnZXRpZXJlIGFiIGV0d2EgS2F0emVuZ3LDtsOfZSDigJMgZWdhbCBvYiBLYXR6ZSwgS3VoIG9kZXIgRWxl
ZmFudD8iLCJhIjpbIkV0d2EgMjEgU2VrdW5kZW4iLCJFdHdhIDIgU2VrdW5kZW4iLCJFdHdhIDIgTWludXRlbiIsIkplIGdyw7bD
n2VyLCBkZXN0byBsw6RuZ2VyIl0sImZhY3QiOiJEYXMg4oCeR2VzZXR6IGRlcyBVcmluaWVyZW5z4oCcIGJla2FtIDIwMTUgZGVu
IElnLU5vYmVscHJlaXM6IEdyb8OfZSBUaWVyZSBoYWJlbiBlaW5lIGzDpG5nZXJlIEhhcm5yw7ZocmUsIGluIGRlciBkaWUgU2No
d2Vya3JhZnQgZGVuIFN0cmFobCBiZXNjaGxldW5pZ3QuIE3DpHVzZSAmIENvLiBwaW5rZWxuIGRhZ2VnZW4gaW4gVHLDtnBmY2hl
bi4ifSx7ImlkIjoxNDMsImNhdCI6ImtsbyIsInEiOiJXYXJ1bSBwdXBzdCBtYW4gbmFjaCBCb2huZW4gc28gdmllbD8iLCJhIjpb
IkRhcm1iYWt0ZXJpZW4gdmVyZ8OkcmVuIGJlc3RpbW10ZSBadWNrZXIiLCJCb2huZW4gZW50aGFsdGVuIEx1ZnQiLCJCb2huZW4g
cmVpemVuIGRlbiBTY2hsaWXDn211c2tlbCIsIkRpZSBCb2huZW4gd29sbGVuIHdpZWRlciByYXVzIl0sImZhY3QiOiJCb2huZW4g
ZW50aGFsdGVuIE1laHJmYWNoenVja2VyLCBkaWUgd2lyIHNlbGJzdCBuaWNodCB2ZXJkYXVlbiBrw7ZubmVuLiBFcnN0IGRpZSBC
YWt0ZXJpZW4gaW0gRGlja2Rhcm0gbWFjaGVuIHNpY2ggZGFyw7xiZXIgaGVyIOKAkyB1bmQgcHJvZHV6aWVyZW4gZGFiZWkgR2Fz
LiJ9LHsiaWQiOjE0NCwiY2F0Ijoia2xvIiwicSI6Ik1hbGFyaWEtTcO8Y2tlbiBtw7ZnZW4gbGF1dCBlaW5lciBTdHVkaWUgKEln
LU5vYmVscHJlaXMgMjAwNikgZGVuIEdlcnVjaCB2b24gTGltYnVyZ2VyIEvDpHNlIGdlbmF1c28gd2llIGRlbiB2b24g4oCmIiwi
YSI6WyLigKYgU2Nod2Vpw59mw7zDn2VuIiwi4oCmIE11bmRnZXJ1Y2giLCLigKYgUHVwc2VuIiwi4oCmIGZyaXNjaCBnZWR1c2No
dGVyIEhhdXQiXSwiZmFjdCI6IkJlaSBMaW1idXJnZXIgdW5kIGJlaSBGw7zDn2VuIHNpbmQgdmVyd2FuZHRlIEJha3RlcmllbiBh
bSBXZXJrIOKAkyBkZXIgS8Okc2UgcmllY2h0IG5pY2h0IG9obmUgR3J1bmQgbmFjaCBLw6RzZWbDvMOfZW4uIn0seyJpZCI6MTQ1
LCJjYXQiOiJrbG8iLCJxIjoiS2FubiBlaW4gUHVwcyBicmVubmVuPyIsImEiOlsiSmEsIHdpcmtsaWNoIiwiTmVpbiwgbmllbWFs
cyIsIk51ciBiZWkgTcOkbm5lcm4iLCJOdXIgbmFjaCBDaGlsaSBjb24gQ2FybmUgbWl0IGV4dHJhIEJvaG5lbiJdLCJmYWN0Ijoi
V2Fzc2Vyc3RvZmYgdW5kIGJlaSBtYW5jaGVuIE1lbnNjaGVuIE1ldGhhbiBzaW5kIGJyZW5uYmFyLiBCZWkgRGFybXNwaWVnZWx1
bmdlbiBtaXQgZWxla3RyaXNjaGVuIEluc3RydW1lbnRlbiBpc3QgZGFzIHNvZ2FyIGVpbiBiZWthbm50ZXMgUmlzaWtvLiBCaXR0
ZSBuaWNodCBuYWNobWFjaGVuISJ9LHsiaWQiOjE0NiwiY2F0Ijoia2xvIiwicSI6IldpZSB2aWVsZSBCYWt0ZXJpZW4gbGViZW4g
aW4gdW5kIGF1ZiB1bnMg4oCTIHZlcmdsaWNoZW4gbWl0IHVuc2VyZW4gZWlnZW5lbiBLw7ZycGVyemVsbGVuPyIsImEiOlsiRXR3
YSBnbGVpY2ggdmllbGUiLCJaZWhubWFsIHNvIHZpZWxlIiwiTnVyIGVpbiBwYWFyIFRhdXNlbmQiLCJLZWluZSDigJMgd2lyIHNp
bmQgc3RlcmlsIl0sImZhY3QiOiJFaW5lIE5ldWJlcmVjaG51bmcgKDIwMTYpIGthbSBhdWYgcnVuZCAzOCBCaWxsaW9uZW4gQmFr
dGVyaWVuIHVuZCAzMCBCaWxsaW9uZW4gS8O2cnBlcnplbGxlbi4gRGllIG9mdCB6aXRpZXJ0ZSBaYWhsIOKAnnplaG5tYWwgc28g
dmllbGXigJwgd2FyIG51ciBlaW5lIGdyb2JlIFNjaMOkdHp1bmcgYXVzIGRlbiAxOTcwZXJuLiJ9LHsiaWQiOjE0NywiY2F0Ijoi
a2xvIiwicSI6IldpZSB2aWVsIGtvc3RldGUgZGllIG5ldWUgV2VsdHJhdW0tVG9pbGV0dGUgZGVyIE5BU0EgKDIwMjApPyIsImEi
OlsiUnVuZCAyMyBNaWxsaW9uZW4gRG9sbGFyIiwiUnVuZCAyLjMwMCBEb2xsYXIiLCJSdW5kIDIzMC4wMDAgRG9sbGFyIiwiTmlj
aHRzIOKAkyBSZXN0cG9zdGVuIHZvbSBCYXVtYXJrdCJdLCJmYWN0IjoiRGFyaW4gc3RlY2tlbiBzZWNocyBKYWhyZSBFbnR3aWNr
bHVuZyB1bmQgendlaSBFeGVtcGxhcmUuIERhcyBLbG8gc2F1Z3QgYWxsZXMgYWIg4oCTIHVuZCBhdWYgZGVyIElTUyB3aXJkIGF1
cyBkZW0gVXJpbiB3aWVkZXIgVHJpbmt3YXNzZXIuIn0seyJpZCI6MTQ4LCJjYXQiOiJrbG8iLCJxIjoiTmFjaCB3ZW0gaXN0IGlu
IEphcGFuIGRhcyBQaMOkbm9tZW4gYmVuYW5udCwgZGFzcyBtYW4gaW0gQnVjaGxhZGVuIHBsw7Z0emxpY2ggYXVmcyBLbG8gbXVz
cz8iLCJhIjpbIk5hY2ggZWluZXIgTGVzZXJicmllZi1TY2hyZWliZXJpbiIsIk5hY2ggZWluZW0gS2xvcGFwaWVyLUhlcnN0ZWxs
ZXIiLCJOYWNoIGVpbmVtIFN1bW8tUmluZ2VyIiwiTmFjaCBlaW5lbSBNYW5nYS1aZWljaG5lciJdLCJmYWN0IjoiTWFyaWtvIEFv
a2kgc2NocmllYiAxOTg1IGFuIGVpbmUgQsO8Y2hlci1aZWl0c2NocmlmdCwgZGFzcyBzaWUgaW4gQnVjaGzDpGRlbiBpbW1lciBh
dWZzIEtsbyBtdXNzLiBEYW5hY2ggbWVsZGV0ZW4gc2ljaCB2aWVsZSBtaXQgZGVtc2VsYmVuIFByb2JsZW0uIFdvcmFuIGVzIGxp
ZWd0LCBpc3QgYmlzIGhldXRlIHVua2xhci4ifSx7ImlkIjoxNDksImNhdCI6ImtsbyIsInEiOiJXaWUgaMOkbmd0IGRhcyBLbG9w
YXBpZXIgaW4gZGVuIFplaWNobnVuZ2VuIHp1bSBPcmlnaW5hbC1QYXRlbnQgdm9uIDE4OTE/IiwiYSI6WyLDnGJlciBkaWUgUm9s
bGUsIEJsYXR0IHZvcm5lIiwiVW50ZXIgZGVyIFJvbGxlLCBCbGF0dCBoaW50ZW4iLCJBbHMgbG9zZXIgU3RhcGVsIGltIEtvcmIi
LCJBYndlY2hzZWxuZCDigJMgamUgbmFjaCBMYXVuZSJdLCJmYWN0IjoiU28gemVpZ2VuIGVzIGRpZSBaZWljaG51bmdlbiB6dSBT
ZXRoIFdoZWVsZXJzIFVTLVBhdGVudC4gSW0gVGV4dCBzdGVodCBkYXp1IGFsbGVyZGluZ3MgbmljaHRzIOKAkyBkZXIgU3RyZWl0
IGluIHZpZWxlbiBXR3MgaXN0IGRhbWl0IGFsc28gbmljaHQgZ2FueiBiZWVuZGV0LiJ9LHsiaWQiOjE1MCwiY2F0Ijoia2xvIiwi
cSI6IldpZSB2aWVsZSB2ZXJzY2hpZWRlbmUgQmFrdGVyaWVuYXJ0ZW4gZmFuZGVuIFVTLUZvcnNjaGVyICgyMDEyKSBpbiBydW5k
IDYwIEJhdWNobmFiZWxuPyIsImEiOlsiw5xiZXIgMi4wMDAiLCJSdW5kIDIwIiwiUnVuZCAyMDAiLCJLZWluZSDigJMgQmF1Y2hu
YWJlbCBzaW5kIHNhdWJlciJdLCJmYWN0IjoiVmllbGUgZGF2b24ga2FubnRlIGRpZSBGb3JzY2h1bmcgbm9jaCBnYXIgbmljaHQu
IEVpbiBUZWlsbmVobWVyIGhhdHRlIGVpbmUgQmFrdGVyaWVuYXJ0LCBkaWUgbWFuIG51ciBhdXMgamFwYW5pc2NoZXIgRXJkZSBr
YW5udGUg4oCTIGRhYmVpIHdhciBlciBuaWUgaW4gSmFwYW4uIn0seyJpZCI6MTUxLCJjYXQiOiJrbG8iLCJxIjoiV2llIGhlacOf
dCBkZXIgRHJhbmcsIGt1cnogbmFjaCBkZW0gRXNzZW4gYXVmcyBLbG8genUgbcO8c3Nlbj8iLCJhIjpbIkdhc3Ryb2tvbGlzY2hl
ciBSZWZsZXgiLCJEYXJtLUV4cHJlc3MtU3luZHJvbSIsIlBvc3RwcmFuZGlhbGUgUGFuaWsiLCJNYWdlbi1Sw7xja3N0b8OfLUVm
ZmVrdCJdLCJmYWN0IjoiS29tbXQgRXNzZW4gaW4gZGVuIE1hZ2VuLCByZWd0IGRhcyBkZW4gRGlja2Rhcm0gYW4sIFBsYXR6IHp1
IHNjaGFmZmVuLiBCZWkgQmFieXMgc2llaHQgbWFuIGRhcyBiZXNvbmRlcnMgb2Z0IOKAkyBkaXJla3QgbmFjaCBkZW0gVHJpbmtl
biBpc3QgZGllIFdpbmRlbCB2b2xsLiJ9LHsiaWQiOjE1MiwiY2F0Ijoia2xvIiwicSI6IkhpbGZ0IGVzLCBhdWYgZWluZW4gUXVh
bGxlbnN0aWNoIHp1IHBpbmtlbG4/IiwiYSI6WyJOZWluLCBkYXMga2FubiBlcyBzb2dhciBzY2hsaW1tZXIgbWFjaGVuIiwiSmEs
IGRhcyBBbW1vbmlhayBuZXV0cmFsaXNpZXJ0IGRhcyBHaWZ0IiwiSmEsIGFiZXIgbnVyIG1pdCBNb3JnZW51cmluIiwiTnVyLCB3
ZW5uIGVpbiBGcmV1bmQgcGlua2VsdCJdLCJmYWN0IjoiUGlwaSBrYW5uIG5vY2ggbmljaHQgYXVzZ2Vsw7ZzdGUgTmVzc2Vsa2Fw
c2VsbiBzb2dhciB6dW0gRmV1ZXJuIGJyaW5nZW4uIEJlc3NlcjogVGVudGFrZWwgbWl0IE1lZXJ3YXNzZXIgYWJzcMO8bGVuIOKA
kyBiZWkgbWFuY2hlbiBRdWFsbGVuYXJ0ZW4gaGlsZnQgYXVjaCBFc3NpZy4ifSx7ImlkIjoxNTMsImNhdCI6ImtsbyIsInEiOiJX
YXJ1bSBzYW1tZWxuIHNpY2ggdm9yIGFsbGVtIGJlaSBiZWhhYXJ0ZW4gTcOkbm5lcm4gRmx1c2VuIGltIEJhdWNobmFiZWw/Iiwi
YSI6WyJEaWUgQmF1Y2hoYWFyZSBzY2hpZWJlbiBGYXNlcm4gaGluZWluIiwiRGllIEhhdXQgYmlsZGV0IEZsdXNlbiIsIkRhcyBz
aW5kIFJlc3RlIGF1cyBkZW0gTXV0dGVybGVpYiIsIk3DpG5uZXIgZHVzY2hlbiBzZWx0ZW5lciJdLCJmYWN0IjoiRWluIFdpZW5l
ciBDaGVtaWtlciBzYW1tZWx0ZSBkcmVpIEphaHJlIGxhbmcgc2VpbmUgZWlnZW5lbiBOYWJlbGZsdXNlbiDigJMgNTAzIFN0w7xj
ay4gRGllIEhhYXJlIHdpcmtlbiB3aWUgV2lkZXJoYWtlbiBmw7xyIFNoaXJ0LUZhc2Vybi4gTmFjaCBkZW0gUmFzaWVyZW4gd2Fy
IFNjaGx1c3MgbWl0IEZsdXNlbi4ifSx7ImlkIjoxNTQsImNhdCI6ImtsbyIsInEiOiJXaWUgdmllbCBQaXBpIHN0ZWNrdGUgbGF1
dCBrYW5hZGlzY2hlbiBGb3JzY2hlcm4gKDIwMTcpIGluIGVpbmVtIGdyb8OfZW4gw7ZmZmVudGxpY2hlbiBTY2h3aW1tYmVja2Vu
PyIsImEiOlsiUnVuZCA3NSBMaXRlciIsIlJ1bmQgNzUgTWlsbGlsaXRlciIsIlJ1bmQgNy41MDAgTGl0ZXIiLCJHYXIga2VpbnMg
4oCTIENobG9yIGzDtnN0IGVzIGF1ZiJdLCJmYWN0IjoiR2VtZXNzZW4gw7xiZXIgZWluZW4gU8O8w59zdG9mZiwgZGVuIGRlciBL
w7ZycGVyIHVudmVyw6RuZGVydCBhdXNzY2hlaWRldCDigJMgaW4gZWluZW0gQmVja2VuIG1pdCBydW5kIDgzMC4wMDAgTGl0ZXJu
LiBEZXIgdHlwaXNjaGUgSGFsbGVuYmFkLUdlcnVjaCBrb21tdCDDvGJyaWdlbnMgdm9uIENobG9yLCBkYXMgbWl0IFBpcGkgdW5k
IFNjaHdlacOfIHJlYWdpZXJ0LiJ9LHsiaWQiOjIwMiwiY2F0Ijoic2V4IiwicSI6IkluIHdlbGNoZSBSaWNodHVuZyBuZWlnZW4g
ZGllIG1laXN0ZW4gTWVuc2NoZW4gYmVpbSBLw7xzc2VuIGRlbiBLb3BmPyIsImEiOlsiTmFjaCByZWNodHMiLCJOYWNoIGxpbmtz
IiwiR2xlaWNoIG9mdCByZWNodHMgd2llIGxpbmtzIiwiS29tbXQgYXVmcyBCaWVyIGFuIl0sImZhY3QiOiJFaW5lIGluIOKAnk5h
dHVyZeKAnCB2ZXLDtmZmZW50bGljaHRlIFN0dWRpZSAoMjAwMykgYmVvYmFjaHRldGUga8O8c3NlbmRlIFBhYXJlIGluIGRlciDD
lmZmZW50bGljaGtlaXQ6IFJ1bmQgendlaSBEcml0dGVsIG5laWd0ZW4gZGVuIEtvcGYgbmFjaCByZWNodHMuIn0seyJpZCI6MjAz
LCJjYXQiOiJzZXgiLCJxIjoiV2llIHZpZWxlIEJha3RlcmllbiB3ZXJkZW4gYmVpIGVpbmVtIDEwLVNla3VuZGVuLVp1bmdlbmt1
c3Mgw7xiZXJ0cmFnZW4/IiwiYSI6WyJSdW5kIDgwIE1pbGxpb25lbiIsIlJ1bmQgODAiLCJSdW5kIDguMDAwIiwiS2VpbmUg4oCT
IExpZWJlIGRlc2luZml6aWVydCJdLCJmYWN0IjoiRGFzIGZhbmRlbiBuaWVkZXJsw6RuZGlzY2hlIEZvcnNjaGVyIDIwMTQgaGVy
YXVzLiBQYWFyZSwgZGllIHNpY2ggb2Z0IGvDvHNzZW4sIGhhYmVuIGVpbmUgw6RobmxpY2hlcmUgTXVuZGZsb3JhLiJ9LHsiaWQi
OjIwNCwiY2F0Ijoic2V4IiwicSI6IldvcmF1cyBiZXN0YW5kZW4gZGllIMOkbHRlc3RlbiBlcmhhbHRlbmVuIEtvbmRvbWUgKHVt
IDE2NDAsIEJ1cmcgRHVkbGV5IGluIEVuZ2xhbmQpPyIsImEiOlsiQXVzIFRpZXJkYXJtIiwiQXVzIEthdXRzY2h1ayIsIkF1cyBM
ZWRlciIsIkF1cyBnZXN0cmlja3RlciBXb2xsZSJdLCJmYWN0IjoiU2llIGxhZ2VuIGluIGVpbmVyIGFsdGVuIExhdHJpbmUgZGVy
IEJ1cmcuIEtvbmRvbWUgYXVzIEd1bW1pIGdpYnQgZXMgc2VpdCBkZW0gMTkuIEphaHJodW5kZXJ0LCBhdXMgTGF0ZXggc2VpdCBk
ZW4gMTkyMGVybi4ifSx7ImlkIjoyMDUsImNhdCI6InNleCIsInEiOiJXb2bDvHIgd3VyZGUgZGVyIFdpcmtzdG9mZiB2b24gVmlh
Z3JhIHVyc3Byw7xuZ2xpY2ggZXJmb3JzY2h0PyIsImEiOlsiR2VnZW4gSGVyenNjaG1lcnplbiIsIkdlZ2VuIEhhYXJhdXNmYWxs
IiwiR2VnZW4gSGV1c2NobnVwZmVuIiwiQWxzIFNjaGxhZm1pdHRlbCBmw7xyIFNlbmlvcmVuIl0sImZhY3QiOiJFaWdlbnRsaWNo
IHNvbGx0ZSBlcyBnZWdlbiBCcnVzdGVuZ2UgKEFuZ2luYSBwZWN0b3JpcykgaGVsZmVuLiBJbiBkZW4gU3R1ZGllbiBmaWVsIGRh
bm4gZWluZSDDvGJlcnJhc2NoZW5kZSBOZWJlbndpcmt1bmcgYXVmLiAxOTk4IGthbSBWaWFncmEgYWxzIFBvdGVuem1pdHRlbCBh
dWYgZGVuIE1hcmt0LiJ9LHsiaWQiOjIwNiwiY2F0Ijoic2V4IiwicSI6IldpZSBsYW5nZSBkYXVlcnQgU2V4ICh2b20gRWluZHJp
bmdlbiBiaXMgenVtIFNhbWVuZXJndXNzKSBsYXV0IGVpbmVyIFN0b3BwdWhyLVN0dWRpZSBtaXQgNTAwIFBhYXJlbiBpbSBNaXR0
ZWw/IiwiYSI6WyJFdHdhIDUgYmlzIDYgTWludXRlbiIsIkV0d2EgMSBNaW51dGUiLCJFdHdhIDIwIE1pbnV0ZW4iLCJFaW5lIFN0
dW5kZSDigJMgc2FnZW4gZGllIE3DpG5uZXIiXSwiZmFjdCI6IkRlciBtaXR0bGVyZSBXZXJ0IChNZWRpYW4pIGxhZyBiZWkgNSw0
IE1pbnV0ZW4g4oCTIG1pdCByaWVzaWdlbiBVbnRlcnNjaGllZGVuOiB2b24gdW50ZXIgZWluZXIgTWludXRlIGJpcyDDvGJlciA0
MCBNaW51dGVuLiJ9LHsiaWQiOjIwNywiY2F0Ijoic2V4IiwicSI6IldpZSB2aWVsZSBLYWxvcmllbiB2ZXJicmFubnRlbiBNw6Ru
bmVyIGluIGVpbmVyIGthbmFkaXNjaGVuIFN0dWRpZSBwcm8gU2V4LVNlc3Npb24gKGltIFNjaG5pdHQgcnVuZCAyNSBNaW51dGVu
KT8iLCJhIjpbIlJ1bmQgMTAwIGtjYWwiLCJSdW5kIDEwIGtjYWwiLCJSdW5kIDUwMCBrY2FsIiwiU28gdmllbCB3aWUgZWluIGdh
bnplciBEw7ZuZXIiXSwiZmFjdCI6IkZyYXVlbiBrYW1lbiBhdWYgcnVuZCA3MCBrY2FsLiAzMCBNaW51dGVuIGF1ZiBkZW0gTGF1
ZmJhbmQgdmVyYnJhbm50ZW4gaW4gZGVyc2VsYmVuIFN0dWRpZSBmYXN0IGRyZWltYWwgc28gdmllbC4ifSx7ImlkIjoyMDgsImNh
dCI6InNleCIsInEiOiJXaWUgbGFuZyBpc3QgZWluIGVyaWdpZXJ0ZXIgUGVuaXMgbGF1dCBlaW5lciBBdXN3ZXJ0dW5nICgyMDE1
KSB2b24gTWVzc3VuZ2VuIGFuIMO8YmVyIDE1LjAwMCBNw6RubmVybiBpbSBTY2huaXR0PyIsImEiOlsiRXR3YSAxMyBjbSIsIkV0
d2EgOSBjbSIsIkV0d2EgMTggY20iLCJFdHdhIDIyIGNtIOKAkyBzYWdlbiBhbGxlIE3DpG5uZXIiXSwiZmFjdCI6IkdlbWVzc2Vu
IGhhYmVuIEZhY2hsZXV0ZSwgbmljaHQgZGllIE3DpG5uZXIgc2VsYnN0LiBJbSBzY2hsYWZmZW4gWnVzdGFuZCB3YXJlbiBlcyBp
bSBTY2huaXR0IGd1dCA5IGNtLiJ9LHsiaWQiOjIwOSwiY2F0Ijoic2V4IiwicSI6IldlbGNoZXMgVGllciBoYXQgaW0gVmVyaMOk
bHRuaXMgenVyIEvDtnJwZXJncsO2w59lIGRlbiBsw6RuZ3N0ZW4gUGVuaXM/IiwiYSI6WyJEaWUgU2VlcG9ja2UiLCJEZXIgQmxh
dXdhbCIsIkRlciBFbGVmYW50IiwiRGFzIFBmZXJkIl0sImZhY3QiOiJEZXIgUGVuaXMgZGVyIGZlc3RzaXR6ZW5kZW4gS3JlYnN0
aWVyZSBrYW5uIGJpcyB6dW0gQWNodGZhY2hlbiBpaHJlciBLw7ZycGVybMOkbmdlIGVycmVpY2hlbiDigJMgc28gZmluZGVuIHNp
ZSBQYXJ0bmVyLCBvaG5lIHNpY2ggdm9tIEZsZWNrIHp1IGJld2VnZW4uIn0seyJpZCI6MjExLCJjYXQiOiJzZXgiLCJxIjoiV2ll
IHBhYXJlbiBzaWNoIEJldHR3YW56ZW4/IiwiYSI6WyJFciBzdGljaHQgaWhyIGluIGRlbiBLw7ZycGVyIiwiR2FyIG5pY2h0IOKA
kyBzaWUga2xvbmVuIHNpY2giLCJOdXIgZWlubWFsIGltIExlYmVuIiwiT2huZSBqZWRlIEJlcsO8aHJ1bmciXSwiZmFjdCI6IkRh
cyBoZWnDn3Qg4oCedHJhdW1hdGlzY2hlIEJlZnJ1Y2h0dW5n4oCcOiBEYXMgTcOkbm5jaGVuIGR1cmNoc3RpY2h0IGRlbiBIaW50
ZXJsZWliIGRlcyBXZWliY2hlbnMgdW5kIHNwcml0enQgc2VpbiBTcGVybWEgZGlyZWt0IGluIGlocmUgTGVpYmVzaMO2aGxlLiJ9
LHsiaWQiOjIxMywiY2F0Ijoic2V4IiwicSI6IldhcyBwYXNzaWVydCBpbiBlaW5lciBDbG93bmZpc2NoLUdydXBwZSwgd2VubiBk
YXMgV2VpYmNoZW4gc3RpcmJ0PyIsImEiOlsiRGFzIGdyw7bDn3RlIE3DpG5uY2hlbiB3aXJkIFdlaWJjaGVuIiwiRGllIEdydXBw
ZSBsw7ZzdCBzaWNoIGF1ZiIsIkVpbiBXZWliY2hlbiBrb21tdCB2b24gYXXDn2VuIiwiQWxsZSBNw6RubmNoZW4gc3RlcmJlbiJd
LCJmYWN0IjoiQ2xvd25maXNjaGUgc2luZCB6dWVyc3QgYWxsZSBtw6RubmxpY2guIEltIGVjaHRlbiBMZWJlbiB3w6RyZSBOZW1v
cyBWYXRlciBuYWNoIGRlbSBUb2QgZGVyIE11dHRlciBhbHNvIHp1bSBXZWliY2hlbiBnZXdvcmRlbiDigKYifSx7ImlkIjoyMTQs
ImNhdCI6InNleCIsInEiOiJCZWkgd2VsY2hlbiBUaWVyZW4gd2VyZGVuIGRpZSBNw6RubmNoZW4gc2Nod2FuZ2VyPyIsImEiOlsi
U2VlcGZlcmRjaGVuIiwiS2Fpc2VycGluZ3VpbmUiLCJEZWxmaW5lIiwiS8Okbmd1cnVzIl0sImZhY3QiOiJEYXMgV2VpYmNoZW4g
bGVndCBkaWUgRWllciBpbiBlaW5lIEJydXR0YXNjaGUgYW0gQmF1Y2ggZGVzIE3DpG5uY2hlbnMuIEVyIHRyw6RndCBzaWUgYXVz
IHVuZCBicmluZ3QgZGllIEp1bmdlbiB6dXIgV2VsdC4ifSx7ImlkIjoyMTYsImNhdCI6InNleCIsInEiOiJXb21pdCB2ZXJzdWNo
dGVuIGNoaW5lc2lzY2hlIFpvb3MsIFBhbmRhcyBpbiBQYWFydW5nc2xhdW5lIHp1IGJyaW5nZW4/IiwiYSI6WyJNaXQgVmlkZW9z
IHZvbiBQYW5kYS1TZXgiLCJNaXQgRHVmdGtlcnplbiIsIk1pdCBCYW1idXMtU2NobmFwcyIsIk1pdCBTY2hhdW1iw6RkZXJuIl0s
ImZhY3QiOiJEYXMg4oCeUGFuZGEtUG9ybm/igJwtUHJvZ3JhbW0gc29sbHRlIHplaWdlbiwgd2llIGVzIGdlaHQuIEhldXRlIGts
YXBwdCBkaWUgWnVjaHQgaW4gR2VmYW5nZW5zY2hhZnQgZGV1dGxpY2ggYmVzc2VyLiJ9LHsiaWQiOjIxNywiY2F0Ijoic2V4Iiwi
cSI6IldhcyBiZXNjaHJlaWJ0IGRlciDigJ5Db29saWRnZS1FZmZla3TigJw/IiwiYSI6WyJNZWhyIEx1c3QgZHVyY2ggbmV1ZSBQ
YXJ0bmVyIiwiV2VuaWdlciBMdXN0IGJlaSBIaXR6ZSIsIk1laHIgTHVzdCBpbSBGcsO8aGxpbmciLCJNZWhyIFRyZXVlIGR1cmNo
IEt1c2NoZWxuIl0sImZhY3QiOiJCZW5hbm50IG5hY2ggVVMtUHLDpHNpZGVudCBDYWx2aW4gQ29vbGlkZ2Ugd2VnZW4gZWluZXIg
QW5la2RvdGUgw7xiZXIgSMOkaG5lIOKAkyBkaWUgYWJlciB3b2hsIGVyZnVuZGVuIGlzdC4gRGVyIEVmZmVrdCBzZWxic3QgaXN0
IGJlaSB2aWVsZW4gVGllcmFydGVuIGJlbGVndC4ifSx7ImlkIjoyMTksImNhdCI6InNleCIsInEiOiJXYXMgYmVkZXV0ZXQgZGVy
IG1lZGl6aW5pc2NoZSBCZWdyaWZmIOKAnlByaWFwaXNtdXPigJw/IiwiYSI6WyJEYXVlcmVyZWt0aW9uIG9obmUgTHVzdCIsIkFu
Z3N0IHZvciBTZXgiLCJTZXggaW0gRnJlaWVuIiwiw5xiZXJtw6TDn2lnZXMgS8O8c3NlbiJdLCJmYWN0IjoiQmVuYW5udCBuYWNo
IGRlbSBncmllY2hpc2NoZW4gRnJ1Y2h0YmFya2VpdHNnb3R0IFByaWFwb3MuIEjDpGx0IGVpbmUgRXJla3Rpb24gbMOkbmdlciBh
bHMgdmllciBTdHVuZGVuIGFuLCBpc3QgZGFzIGVpbiBOb3RmYWxsLiJ9LHsiaWQiOjIyMCwiY2F0Ijoic2V4IiwicSI6IldhcnVt
IGxpZWdlbiBkaWUgSG9kZW4gYXXDn2VyaGFsYiBkZXMgS8O2cnBlcnM/IiwiYSI6WyJTcGVybWllbiBtw7ZnZW4gZXMga8O8aGwi
LCJEYW1pdCBzaWUgbWVociBQbGF0eiBoYWJlbiIsIlp1bSBTY2h1dHogdm9yIFN0w7bDn2VuIiwiRGFtaXQgbWFuIHdhcyB6dW0g
S3JhdHplbiBoYXQiXSwiZmFjdCI6IlNwZXJtaWVuIGVudHN0ZWhlbiBhbSBiZXN0ZW4gZWluIHBhYXIgR3JhZCB1bnRlciBLw7Zy
cGVydGVtcGVyYXR1ci4gQmVpIEvDpGx0ZSB6aWVodCBlaW4gTXVza2VsIGRpZSBIb2RlbiBuw6RoZXIgYW4gZGVuIEvDtnJwZXIu
In0seyJpZCI6MjIxLCJjYXQiOiJzZXgiLCJxIjoiV2VsY2hlciBIb2RlbiBow6RuZ3QgYmVpIGRlbiBtZWlzdGVuIE3DpG5uZXJu
IHRpZWZlcj8iLCJhIjpbIkRlciBsaW5rZSIsIkRlciByZWNodGUiLCJCZWlkZSBpbW1lciBnbGVpY2giLCJEYXMgd2VjaHNlbHQg
dMOkZ2xpY2giXSwiZmFjdCI6IkRlciByZWNodGUgc2l0enQgbWVpc3QgZXR3YXMgaMO2aGVyIHVuZCBpc3QgZGFmw7xyIG9mdCBl
dHdhcyBncsO2w59lci4gU2Nob24gdmllbGUgYW50aWtlIFN0YXR1ZW4gemVpZ2VuIGRlbiBsaW5rZW4gdGllZmVyLiJ9LHsiaWQi
OjIyMiwiY2F0Ijoic2V4IiwicSI6IkRhcyBhenRla2lzY2hlIFdvcnQgZsO8ciBBdm9jYWRvICjigJ7EgWh1YWNhdGzigJwpIHd1
cmRlIGF1Y2ggYmVudXR6dCBmw7xyIOKApiIsImEiOlsi4oCmIEhvZGVuIiwi4oCmIEJyw7xzdGUiLCLigKYgSGVyeiIsIuKApiBC
YXVjaG5hYmVsIl0sImZhY3QiOiJXb2hsIHdlZ2VuIGRlciBGb3JtLiDDnGJlciBkYXMgc3BhbmlzY2hlIOKAnmFndWFjYXRl4oCc
IHd1cmRlIGRhcmF1cyB1bnNlciBXb3J0IOKAnkF2b2NhZG/igJwuIn0seyJpZCI6MjI0LCJjYXQiOiJzZXgiLCJxIjoiV29oZXIg
a29tbXQgZGFzIFdvcnQg4oCeVmFuaWxsZeKAnD8iLCJhIjpbIlZvbiBsYXRlaW5pc2NoIOKAnnZhZ2luYeKAnCAoU2NoZWlkZSki
LCJWb24g4oCedmFudXPigJwgKGVpdGVsKSIsIlZvbSBOYW1lbiBlaW5lcyBTZWVmYWhyZXJzIiwiVm9tIGF6dGVraXNjaGVuIFdv
cnQgZsO8ciBTY2hvdGUiXSwiZmFjdCI6IlNwYW5pc2NoIOKAnnZhaW5pbGxh4oCcIGhlacOfdCBrbGVpbmUgSMO8bHNlIOKAkyB3
ZWdlbiBkZXIgRm9ybSBkZXIgU2Nob3Rlbi4gRGFzIGxhdGVpbmlzY2hlIOKAnnZhZ2luYeKAnCBiZWRldXRldGUgdXJzcHLDvG5n
bGljaCBTY2h3ZXJ0c2NoZWlkZS4ifSx7ImlkIjoyMjYsImNhdCI6InNleCIsInEiOiJXaWUgdmllbGUgRXJla3Rpb25lbiBoYXQg
ZWluIGdlc3VuZGVyIE1hbm4gdW5nZWbDpGhyIHBybyBOYWNodCBpbSBTY2hsYWY/IiwiYSI6WyIzIGJpcyA1IiwiS2VpbmUiLCJH
ZW5hdSAxIiwiw5xiZXIgMjAiXSwiZmFjdCI6IlNpZSBrb21tZW4gdm9yIGFsbGVtIGltIFJFTS1TY2hsYWYsIGhhYmVuIG1laXN0
IG5pY2h0cyBtaXQgU2V4LVRyw6R1bWVuIHp1IHR1biB1bmQgc2luZCBlaW4gWmVpY2hlbiBmw7xyIGdlc3VuZGUgR2Vmw6TDn2Ug
dW5kIE5lcnZlbi4ifSx7ImlkIjoyMjcsImNhdCI6InNleCIsInEiOiJXYXJ1bSBoYWJlbiBNw6RubmVyIEJydXN0d2FyemVuPyIs
ImEiOlsiRW1icnlvbmVuIHN0YXJ0ZW4gYWxsZSBnbGVpY2giLCJGcsO8aGVyIHN0aWxsdGVuIE3DpG5uZXIgZ2VsZWdlbnRsaWNo
IG1pdCIsIlp1ciBXw6RybWVyZWd1bGllcnVuZyIsIk51ciB6dXIgRGVrbyJdLCJmYWN0IjoiQWxsZSBFbWJyeW9uZW4gZm9sZ2Vu
IGFuZmFuZ3MgZGVtc2VsYmVuIEJhdXBsYW4uIEJydXN0d2FyemVuIHdlcmRlbiBhbmdlbGVndCwgYmV2b3Igc2ljaCBlbnRzY2hl
aWRldCwgb2IgZWluIEp1bmdlIG9kZXIgZWluIE3DpGRjaGVuIGVudHN0ZWh0LiJ9LHsiaWQiOjIyOSwiY2F0Ijoic2V4IiwicSI6
IldpZSB2aWVsZSBOZXJ2ZW5mYXNlcm4gdmVyc29yZ2VuIGRpZSBLbGl0b3JpcyBsYXV0IGVpbmVyIFrDpGhsdW5nIHZvbiAyMDIy
PyIsImEiOlsiw5xiZXIgMTAuMDAwIiwiUnVuZCAxMDAiLCJSdW5kIDEuMDAwIiwiw5xiZXIgMSBNaWxsaW9uIl0sImZhY3QiOiJG
b3JzY2hlciBpbiBPcmVnb24gesOkaGx0ZW4gaW0gU2Nobml0dCBndXQgMTAuMDAwLiBEaWUgbGFuZ2Ugeml0aWVydGUgWmFobCA4
LjAwMCBzdGFtbXRlIHVyc3Byw7xuZ2xpY2ggYXVzIGVpbmVyIFN0dWRpZSBhbiBLw7xoZW4uIn0seyJpZCI6MjMwLCJjYXQiOiJz
ZXgiLCJxIjoiV29ydW0gZ2VodCBlcyBpbSBpbmRpc2NoZW4g4oCeS2FtYXN1dHJh4oCcIHp1bSBncsO2w590ZW4gVGVpbD8iLCJh
IjpbIlVtIExpZWJlIHVuZCBMZWJlbnNrdW5zdCIsIkZhc3QgbnVyIHVtIFNleHN0ZWxsdW5nZW4iLCJVbSBZb2dhIGbDvHIgUGFh
cmUiLCJVbSBLb2NocmV6ZXB0ZSJdLCJmYWN0IjoiTnVyIGVpbiBUZWlsIGRlcyDDvGJlciAxLjUwMCBKYWhyZSBhbHRlbiBXZXJr
cyBiZXNjaHJlaWJ0IFN0ZWxsdW5nZW4uIEVzIGdlaHQgYXVjaCB1bSBQYXJ0bmVyc3VjaGUsIEVoZSB1bmQgZWluIGdlbnVzc3Zv
bGxlcyBMZWJlbi4ifSx7ImlkIjoyMzEsImNhdCI6InNleCIsInEiOiJXYXMgbWFjaHQgZGFzIEdvdHRlc2FuYmV0ZXJpbi1XZWli
Y2hlbiBtYW5jaG1hbCBiZWkgZGVyIFBhYXJ1bmc/IiwiYSI6WyJFcyBmcmlzc3QgZGVtIE3DpG5uY2hlbiBkZW4gS29wZiBhYiIs
IkVzIHZlcnN0ZWNrdCBkYXMgTcOkbm5jaGVuIiwiRXMgZsO8dHRlcnQgZGFzIE3DpG5uY2hlbiIsIkVzIHNpbmd0IGbDvHIgZGFz
IE3DpG5uY2hlbiJdLCJmYWN0IjoiSW4gZGVyIE5hdHVyIHBhc3NpZXJ0IGRhcyBzZWx0ZW5lciBhbHMgaW0gTGFib3IuIERhcyBN
w6RubmNoZW4ga2FubiBzaWNoIMO8YnJpZ2VucyBhdWNoIG9obmUgS29wZiBub2NoIHdlaXRlciBwYWFyZW4uIn0seyJpZCI6MjMy
LCJjYXQiOiJzZXgiLCJxIjoiV2llIGxhbmcga2FubiBkZXIgUGVuaXMgZWluZXMgQmxhdXdhbHMgd2VyZGVuPyIsImEiOlsiMiBi
aXMgMyBNZXRlciIsIlJ1bmQgNTAgY20iLCJSdW5kIDEgTWV0ZXIiLCJSdW5kIDEwIE1ldGVyIl0sImZhY3QiOiJEYXMgaXN0IGRl
ciBncsO2w590ZSBQZW5pcyBpbSBnYW56ZW4gVGllcnJlaWNoIOKAkyBpbSBWZXJow6RsdG5pcyB6dW0gYmlzIHp1IDMwIE1ldGVy
IGxhbmdlbiBXYWwgYWJlciBlaGVyIGJlc2NoZWlkZW4uIn0seyJpZCI6MjMzLCJjYXQiOiJzZXgiLCJxIjoiV2VsY2hlcyBUaWVy
IGhhdCBlaW5lbiBQZW5pcyBtaXQgdmllciBLw7ZwZmVuPyIsImEiOlsiRGVyIEFtZWlzZW5pZ2VsIiwiRGVyIE9rdG9wdXMiLCJE
ZXIgRGVsZmluIiwiRGVyIEhpcnNjaCJdLCJmYWN0IjoiQmVpbSBBbWVpc2VuaWdlbCAoRWNoaWRuYSkgd2VyZGVuIGJlaSBkZXIg
UGFhcnVuZyBpbW1lciBudXIgendlaSBkZXIgdmllciBLw7ZwZmUgZ2VudXR6dCDigJMgdW5kIHp3YXIgYWJ3ZWNoc2VsbmQuIn0s
eyJpZCI6MjM0LCJjYXQiOiJzZXgiLCJxIjoiV2FzIHBhc3NpZXJ0IG1pdCBEcm9obmVuIChtw6RubmxpY2hlbiBCaWVuZW4pIG5h
Y2ggZGVyIFBhYXJ1bmcgbWl0IGRlciBLw7ZuaWdpbj8iLCJhIjpbIlNpZSBzdGVyYmVuIiwiU2llIHdlcmRlbiBBcmJlaXRlciIs
IlNpZSBncsO8bmRlbiBlaW4gbmV1ZXMgVm9sayIsIlNpZSB3ZXJkZW4gS8O2bmlnIl0sImZhY3QiOiJCZWkgZGVyIFBhYXJ1bmcg
cmVpw590IGlociBHZXNjaGxlY2h0c3RlaWwgYWIgdW5kIGJsZWlidCBpbiBkZXIgS8O2bmlnaW4gc3RlY2tlbi4gRHJvaG5lbiwg
ZGllIG5pY2h0IHp1bSBadWcga29tbWVuLCB3ZXJkZW4gaW0gU3DDpHRzb21tZXIgYXVzIGRlbSBTdG9jayBnZXdvcmZlbi4ifSx7
ImlkIjoyMzUsImNhdCI6InNleCIsInEiOiJXaWUgb2Z0IHBhYXJlbiBzaWNoIEzDtndlbiBpbiBkZXIgUGFhcnVuZ3N6ZWl0IGFt
IFRhZz8iLCJhIjpbIkR1dHplbmRlIE1hbGUiLCJIw7ZjaHN0ZW5zIGVpbm1hbCIsIkV0d2EgZHJlaW1hbCIsIkdlbmF1IHNpZWJl
bm1hbCJdLCJmYWN0IjoiRWluIHBhYXIgVGFnZSBsYW5nIHBhYXJ0IHNpY2ggZWluIEzDtndlbnBhYXIgZXR3YSBhbGxlIDE1IGJp
cyAzMCBNaW51dGVuIOKAkyBqZWRlcyBNYWwgYWJlciBudXIgZsO8ciBydW5kIDIwIFNla3VuZGVuLiJ9LHsiaWQiOjIzNiwiY2F0
Ijoic2V4IiwicSI6IldpZSBuZW5udCBtYW4gZGllIEFuZ3N0IHZvciBTZXg/IiwiYSI6WyJHZW5vcGhvYmllIiwiTm9tb3Bob2Jp
ZSIsIktvdW1wb3Vub3Bob2JpZSIsIkVyZ29waG9iaWUiXSwiZmFjdCI6Ik5vbW9waG9iaWUgaXN0IGRpZSBBbmdzdCwgb2huZSBI
YW5keSB6dSBzZWluLCBLb3VtcG91bm9waG9iaWUgZGllIEFuZ3N0IHZvciBLbsO2cGZlbiDigJMgdW5kIEVyZ29waG9iaWUgZGll
IEFuZ3N0IHZvciBkZXIgQXJiZWl0LiJ9LHsiaWQiOjIzNywiY2F0Ijoic2V4IiwicSI6IldlbGNoZSBNZW5zY2hlbmFmZmVuIHNp
bmQgZGFmw7xyIGJla2FubnQsIFN0cmVpdCBvZnQgbWl0IFNleCB6dSBzY2hsaWNodGVuPyIsImEiOlsiQm9ub2JvcyIsIkdvcmls
bGFzIiwiT3JhbmctVXRhbnMiLCJHaWJib25zIl0sImZhY3QiOiJCb25vYm9zIHNpbmQg4oCTIHp1c2FtbWVuIG1pdCBTY2hpbXBh
bnNlbiDigJMgdW5zZXJlIGVuZ3N0ZW4gVmVyd2FuZHRlbi4gQmVpIGlobmVuIGVudHNjaMOkcmZlbiBzZXh1ZWxsZSBLb250YWt0
ZSBvZnQgU3Bhbm51bmdlbiBpbiBkZXIgR3J1cHBlLiJ9LHsiaWQiOjIzOCwiY2F0Ijoic2V4IiwicSI6IldpZSBsYW5nZSBrw7Zu
bmVuIFNwZXJtaWVuIGltIEvDtnJwZXIgZGVyIEZyYXUgw7xiZXJsZWJlbj8iLCJhIjpbIkJpcyB6dSA1IFRhZ2UiLCJFdHdhIDEw
IE1pbnV0ZW4iLCJFdHdhIDEgU3R1bmRlIiwiRXR3YSAxIE1vbmF0Il0sImZhY3QiOiJEYXJ1bSBrYW5uIGF1Y2ggU2V4IGVpbiBw
YWFyIFRhZ2Ugdm9yIGRlbSBFaXNwcnVuZyBub2NoIHp1IGVpbmVyIFNjaHdhbmdlcnNjaGFmdCBmw7xocmVuLiJ9LHsiaWQiOjIz
OSwiY2F0Ijoic2V4IiwicSI6IldpZSB2aWVsZSBTcGVybWllbiBzdGVja2VuIGluIGVpbmVtIHR5cGlzY2hlbiBTYW1lbmVyZ3Vz
cz8iLCJhIjpbIkh1bmRlcnRlIE1pbGxpb25lbiIsIkVpbiBwYWFyIFRhdXNlbmQiLCJSdW5kIGVpbmUgTWlsbGlvbiIsIkdlbmF1
IGVpbnMg4oCTIGRlciBTY2huZWxsc3RlIl0sImZhY3QiOiJMYXV0IFdITy1SZWZlcmVuendlcnRlbiBzaW5kIGVzIGJlaSBmcnVj
aHRiYXJlbiBNw6RubmVybiBpbSBNaXR0ZWwgcnVuZCAyNTAgTWlsbGlvbmVuIOKAkyBhbHMgbm9ybWFsIGdlbHRlbiBzY2hvbiBy
dW5kIDQwIE1pbGxpb25lbi4gQmlzIHp1ciBFaXplbGxlIHNjaGFmZmVuIGVzIGRhdm9uIG51ciBzZWhyIHdlbmlnZS4ifSx7Imlk
IjoyNDAsImNhdCI6InNleCIsInEiOiJXb2dlZ2VuIGvDpG1wZnRlIENvcm5mbGFrZXMtRXJmaW5kZXIgSm9obiBIYXJ2ZXkgS2Vs
bG9nZyBzZWluIExlYmVuIGxhbmcgYmVzb25kZXJzIGxlaWRlbnNjaGFmdGxpY2g/IiwiYSI6WyJHZWdlbiBTZWxic3RiZWZyaWVk
aWd1bmciLCJHZWdlbiBHYXJ0ZW56d2VyZ2UiLCJHZWdlbiBTY2hsYWZhbnrDvGdlIiwiR2VnZW4gQsOkcnRlIl0sImZhY3QiOiJF
ciBoaWVsdCBTZWxic3RiZWZyaWVkaWd1bmcgZsO8ciBnZWbDpGhybGljaCB1bmQgZW1wZmFobCBmYWRlIEtvc3QsIHVtIGRpZSBM
dXN0IHp1IGTDpG1wZmVuLiBEYXNzIENvcm5mbGFrZXMgZXh0cmEgZGFnZWdlbiBlcmZ1bmRlbiB3dXJkZW4sIGlzdCBhYmVyIGVp
bmUgw5xiZXJ0cmVpYnVuZy4ifSx7ImlkIjoyNDEsImNhdCI6InNleCIsInEiOiJLYW5uIGVpbiBQZW5pcyBicmVjaGVuPyIsImEi
OlsiSmEsIG1laXN0IGJlaW0gU2V4IiwiTmVpbiwgZGEgaXN0IGphIGtlaW4gS25vY2hlbiBkcmluIiwiTnVyIGltIFdpbnRlciBi
ZWkgRnJvc3QiLCJOdXIgYmVpIE3DpG5uZXJuIMO8YmVyIDgwIl0sImZhY3QiOiJCZWkgZGVyIFBlbmlzZnJha3R1ciByZWnDn3Qg
ZGllIGZlc3RlIEjDvGxsZSBkZXIgU2Nod2VsbGvDtnJwZXIg4oCTIG1laXN0IGJlaW0gU2V4IHVuZCBvZnQgbWl0IGjDtnJiYXJl
bSBLbmFja2VuLiBFaW4gTm90ZmFsbCwgZGVyIG1laXN0IG9wZXJpZXJ0IHdpcmQuIEVpbmVuIEtub2NoZW4gaGF0IGRlciBNZW5z
Y2ggZG9ydCB0YXRzw6RjaGxpY2ggbmljaHQuIn0seyJpZCI6MjQyLCJjYXQiOiJzZXgiLCJxIjoiV2llIGhlacOfdCBkaWUgUGF1
c2UgbmFjaCBkZW0gT3JnYXNtdXMsIGluIGRlciBiZWltIE1hbm4gZXJzdCBtYWwgbmljaHRzIG1laHIgZ2VodD8iLCJhIjpbIlJl
ZnJha3TDpHJ6ZWl0IiwiSGFsYnplaXRwYXVzZSIsIk5hY2hzcGllbHplaXQiLCJMYXRlbnpwaGFzZSJdLCJmYWN0IjoiQmVpIGp1
bmdlbiBNw6RubmVybiBkYXVlcnQgc2llIG9mdCBudXIgTWludXRlbiwgbWl0IGRlbSBBbHRlciBlaGVyIFN0dW5kZW4uIFZpZWxl
IEZyYXVlbiBoYWJlbiBrZWluZSBzbyBkZXV0bGljaGUgUGF1c2UgdW5kIGvDtm5uZW4gbWVocmVyZSBPcmdhc21lbiBuYWNoZWlu
YW5kZXIgaGFiZW4uIn0seyJpZCI6MjQzLCJjYXQiOiJzZXgiLCJxIjoiV2FydW0gc2NocnVtcGZ0IGRlciBQZW5pcyBpbiBrYWx0
ZW0gV2Fzc2VyPyIsImEiOlsiQmx1dGdlZsOkw59lIHZlcmVuZ2VuIHNpY2giLCJFciBzY2jDpG10IHNpY2ggdm9yIGRlbiBMZXV0
ZW4gaW0gU2Nod2ltbWJhZCIsIkRhcyBXYXNzZXIgZHLDvGNrdCBpaG4genVzYW1tZW4iLCJFciB2ZXJsaWVydCBXYXNzZXIiXSwi
ZmFjdCI6IkJlaSBLw6RsdGUgdmVyZW5nZW4gc2ljaCBkaWUgR2Vmw6TDn2UsIGRhbWl0IGRlciBLw7ZycGVyIFfDpHJtZSBzcGFy
dCDigJMgYXVjaCBkZXIgSG9kZW5zYWNrIHppZWh0IHNpY2ggenVzYW1tZW4uIE5hY2ggZGVtIEF1ZnfDpHJtZW4gaXN0IGFsbGVz
IHdpZWRlciBiZWltIEFsdGVuLiJ9LHsiaWQiOjI0NCwiY2F0Ijoic2V4IiwicSI6IldhcyBoYWxmIFBhYXJlbiBpbiBlaW5lbSBu
aWVkZXJsw6RuZGlzY2hlbiBIaXJuc2Nhbi1FeHBlcmltZW50ICgyMDA1KSwgYmVpbSBTZXggaW0gU2Nhbm5lciB6dW0gT3JnYXNt
dXMgenUga29tbWVuPyIsImEiOlsiU29ja2VuIiwiS2VyemVubGljaHQiLCJNdXNpayB2b24gQmFycnkgV2hpdGUiLCJFaW4gR2xh
cyBSb3R3ZWluIl0sImZhY3QiOiJEaWUgRsO8w59lIHd1cmRlbiBrYWx0LiBMYXV0IEJCQy1CZXJpY2h0IGtsYXBwdGUgZXMgbWl0
IFNvY2tlbiBiZWkgcnVuZCA4MCBzdGF0dCA1MCBQcm96ZW50IGRlciBQYWFyZS4gU3R1ZGllbmxlaXRlciBHZXJ0IEhvbHN0ZWdl
OiBEYXMgZ3Jvw59lIFByb2JsZW0gd2FyZW4ga2FsdGUgRsO8w59lLiJ9LHsiaWQiOjI0NSwiY2F0Ijoic2V4IiwicSI6IkRhcyBX
b3J0IOKAnkZlbGxhdGlv4oCcIGtvbW10IHZvbSBsYXRlaW5pc2NoZW4g4oCeZmVsbGFyZeKAnC4gV2FzIGhlacOfdCBkYXM/Iiwi
YSI6WyJTYXVnZW4iLCJGbMO2dGUgc3BpZWxlbiIsIkxlY2tlbiIsIktuaWVuIl0sImZhY3QiOiJEaWUgYWx0ZW4gUsO2bWVyIGhh
dHRlbiBlcnN0YXVubGljaCB2aWVsZSBkZXJiZSBXw7ZydGVyIHJ1bmQgdW0gU2V4IOKAkyB2aWVsZSBkYXZvbiBzdGVoZW4gYWxz
IEtyaXR6ZWxlaWVuIGFuIGRlbiBXw6RuZGVuIHZvbiBQb21wZWppLiJ9LHsiaWQiOjI0NiwiY2F0Ijoic2V4IiwicSI6IldhcyB3
aXJkIGJlaW0gS2FuYW1hcmEgTWF0c3VyaSBpbiBKYXBhbiBqZWRlcyBGcsO8aGphaHIgZHVyY2ggZGllIFN0cmHDn2VuIGdldHJh
Z2VuPyIsImEiOlsiUmllc2lnZSBQZW5pc3NlIiwiUmllc2lnZSBCcsO8c3RlIiwiUmllc2lnZSBTdXNoaS1Sb2xsZW4iLCJSaWVz
aWdlIEtsb3BhcGllcnJvbGxlbiJdLCJmYWN0IjoiRGFzIEZlc3QgYW0gS2FuYXlhbWEtU2NocmVpbiBpbiBLYXdhc2FraSBnaWJ0
IGVzIHNlaXQgMTk2OS4gRXMgZ2lidCBQZW5pcy1MdXRzY2hlciwgdW5kIGRpZSBFaW5uYWhtZW4gZ2VoZW4gYW4gZGllIEhJVi1G
b3JzY2h1bmcuIn0seyJpZCI6MjQ3LCJjYXQiOiJzZXgiLCJxIjoiSW4gZWluZXIgSMO2aGxlIGF1ZiBkZXIgU2Nod8OkYmlzY2hl
biBBbGIgZmFuZCBtYW4gZWluIHJ1bmQgMjguMDAwIEphaHJlIGFsdGVzIOKApiIsImEiOlsi4oCmIFBlbmlzIGF1cyBwb2xpZXJ0
ZW0gU3RlaW4iLCLigKYgS29uZG9tIGF1cyBNYW1tdXRkYXJtIiwi4oCmIExpZWJlc2JyaWVmIGF1ZiBLbm9jaGVuIiwi4oCmIEJl
dHQgYXVzIELDpHJlbmZlbGwiXSwiZmFjdCI6IkRlciBrbmFwcCAyMCBjbSBsYW5nZSBQaGFsbHVzIGF1cyBkZW0gSG9obGUgRmVs
cyB3dXJkZSBhdXMgMTQgQnJ1Y2hzdMO8Y2tlbiB6dXNhbW1lbmdlc2V0enQuIE9iIGVyIGF1Y2ggZWluIFNleHNwaWVsemV1ZyB3
YXIsIGlzdCBTcGVrdWxhdGlvbiDigJMgU3B1cmVuIHplaWdlbiwgZGFzcyBtYW4gZGFtaXQgRmV1ZXJzdGVpbiBiZWFyYmVpdGV0
ZS4ifSx7ImlkIjoyNDgsImNhdCI6InNleCIsInEiOiLigJ5PbmFuaWXigJwgaXN0IG5hY2ggT25hbiBhdXMgZGVyIEJpYmVsIGJl
bmFubnQuIFdhcyB0YXQgT25hbiBkb3J0IGVpZ2VudGxpY2g/IiwiYSI6WyJFciB6b2cgcmVjaHR6ZWl0aWcgcmF1cyIsIkVyIGJl
ZnJpZWRpZ3RlIHNpY2ggc2VsYnN0IiwiRXIgZXJmYW5kIGRhcyBLb25kb20iLCJFciBzY2hsaWVmIG1pdCBkZXIgS2FtZWxpbiBz
ZWluZXMgQnJ1ZGVycyJdLCJmYWN0IjoiRXIgc29sbHRlIG1pdCBkZXIgV2l0d2Ugc2VpbmVzIEJydWRlcnMgZWluIEtpbmQgemV1
Z2VuLCBsaWXDnyBzZWluZW4gU2FtZW4gYWJlciBhdWYgZGllIEVyZGUgZmFsbGVuICgxLiBNb3NlIDM4KS4gTWl0IFNlbGJzdGJl
ZnJpZWRpZ3VuZyBoYXR0ZSBkYXMgYWxzbyBuaWNodHMgenUgdHVuLiJ9LHsiaWQiOjI0OSwiY2F0Ijoic2V4IiwicSI6IldvZ2Vn
ZW4gaGlsZnQgZWluIE9yZ2FzbXVzIGxhdXQgZWluZXIgZGV1dHNjaGVuIFN0dWRpZSAoSWctTm9iZWxwcmVpcyAyMDIxKSBldHdh
IHNvIGd1dCB3aWUgZWluIE1pdHRlbCBhdXMgZGVyIEFwb3RoZWtlPyIsImEiOlsiR2VnZW4gZWluZSB2ZXJzdG9wZnRlIE5hc2Ui
LCJHZWdlbiBNdW5kZ2VydWNoIiwiR2VnZW4gTXVza2Vsa2F0ZXIiLCJHZWdlbiBTb25uZW5icmFuZCJdLCJmYWN0IjoiTmFjaCBk
ZW0gU2V4IHdhciBkaWUgTmFzZSBiaXMgenUgZWluZSBTdHVuZGUgbGFuZyBzbyBmcmVpIHdpZSBtaXQgYWJzY2h3ZWxsZW5kZW0g
TmFzZW5zcHJheSDigJMgYWxsZXJkaW5ncyBudXIgYmVpIGRlbmVuLCBkaWUgdm9yaGVyIHZlcnN0b3BmdCB3YXJlbi4gTmFjaCBk
cmVpIFN0dW5kZW4gd2FyIGRlciBFZmZla3Qgd2VnLiJ9LHsiaWQiOjI1MCwiY2F0Ijoic2V4IiwicSI6IldpZSB2aWVsIEZsw7xz
c2lna2VpdCBrb21tdCBiZWkgZWluZW0gU2FtZW5lcmd1c3MgdW5nZWbDpGhyIHJhdXM/IiwiYSI6WyJFdHdhIGVpbiBUZWVsw7Zm
ZmVsIiwiRXR3YSBlaW4gU2NobmFwc2dsYXMiLCJFdHdhIGVpbmUgS2FmZmVldGFzc2UiLCJFaW4gcGFhciBUcm9wZmVuIl0sImZh
Y3QiOiJMYXV0IFdITy1SZWZlcmVuendlcnRlbiBtZWlzdCBldHdhIDEsNSBiaXMgNSBNaWxsaWxpdGVyLiBTcGVybWllbiBtYWNo
ZW4gZGF2b24gbnVyIGVpbmVuIHdpbnppZ2VuIFRlaWwgYXVzIOKAkyBkZXIgUmVzdCBrb21tdCB2b3IgYWxsZW0gYXVzIFNhbWVu
YmzDpHNjaGVuIHVuZCBQcm9zdGF0YS4ifSx7ImlkIjoyNTEsImNhdCI6InNleCIsInEiOiJXYXJ1bSBzY2hsYWZlbiB2aWVsZSBN
w6RubmVyIG5hY2ggZGVtIFNleCBzbyBzY2huZWxsIGVpbj8iLCJhIjpbIlZlcm11dGxpY2ggd2VnZW4gSG9ybW9uZW4iLCJXZWls
IGRlciBTZXggc28gbGFuZ3dlaWxpZyB3YXIiLCJXZWdlbiBTYXVlcnN0b2ZmbWFuZ2VsIGltIEtvcGYiLCJXZWlsIGRhcyBnYW56
ZSBCbHV0IG5vY2ggdW50ZW4gaW0gUGVuaXMgc3RlY2t0Il0sImZhY3QiOiJHYW56IGdla2zDpHJ0IGlzdCBkYXMgbmljaHQuIE5h
Y2ggZGVtIE9yZ2FzbXVzIHNjaMO8dHRldCBkZXIgS8O2cnBlciB1bnRlciBhbmRlcmVtIFByb2xha3RpbiB1bmQgT3h5dG9jaW4g
YXVzLCBkaWUgZW50c3Bhbm5lbi4gVW5kIG9mdCBmaW5kZXQgU2V4IGphIG9obmVoaW4gYWJlbmRzIGltIEJldHQgc3RhdHQuIn0s
eyJpZCI6MjUyLCJjYXQiOiJzZXgiLCJxIjoiV2llIHZpZWxlIEtvbmRvbWUgbGFnZW4gYmVpIE9seW1waWEgMjAyNCBpbiBQYXJp
cyBmw7xyIGRpZSBTcG9ydGxlciBiZXJlaXQ/IiwiYSI6WyLDnGJlciAyMDAuMDAwIiwiUnVuZCAyLjAwMCIsIlJ1bmQgMjAuMDAw
IiwiS2VpbnMg4oCTIFNwb3J0bGVyIHNpbmQgYnJhdiJdLCJmYWN0IjoiQmVpIHJ1bmQgMTAuNTAwIEF0aGxldGVuIHdhcmVuIGRh
cyBqZWRlIE1lbmdlIHBybyBLb3BmLiBEZW4gUmVrb3JkIGjDpGx0IGFiZXIgUmlvIDIwMTYgbWl0IHJ1bmQgNDUwLjAwMCBTdMO8
Y2suIn0seyJpZCI6NjAxLCJjYXQiOiJwZWlubGljaCIsInEiOiIyMDE2IGdpbmcgYmVpbSBicml0aXNjaGVuIEdlc3VuZGhlaXRz
ZGllbnN0IE5IUyB2ZXJzZWhlbnRsaWNoIGVpbmUgVGVzdC1NYWlsIGFuIDg0MC4wMDAgTGV1dGUuIFdpZSB2aWVsZSBNYWlscyBm
b2xndGVuPyIsImEiOlsiUnVuZCA1MDAgTWlsbGlvbmVuIiwiUnVuZCA1LjAwMCIsIlJ1bmQgODQwLjAwMCIsIkdlbmF1IGVpbmUg
4oCTIGRhbm4gd2FyIFJ1aGUiXSwiZmFjdCI6IkluIG51ciA3NSBNaW51dGVuIOKAkyB3ZWlsIHZpZWxlIGF1ZiDigJ5BbGxlbiBh
bnR3b3J0ZW7igJwga2xpY2t0ZW4sIG9mdCBtaXQgZGVyIEJpdHRlLCBzaWUgYXVzIGRlbSBWZXJ0ZWlsZXIgenUgbmVobWVuLiBE
YXMgTWFpbHN5c3RlbSBnaW5nIGZhc3QgaW4gZGllIEtuaWUuIn0seyJpZCI6NjAyLCJjYXQiOiJwZWlubGljaCIsInEiOiJFaW4g
anVuZ2VyIE1pdGFyYmVpdGVyIGRlciBEZXV0c2NoZW4gQmFuayDDvGJlcndpZXMgMjAxNSBhdXMgVmVyc2VoZW4gcnVuZCA2IE1p
bGxpYXJkZW4gRG9sbGFyLiBXbyB3YXIgc2VpbiBDaGVmPyIsImEiOlsiSW0gVXJsYXViIiwiQXVmIGRlbSBLbG8iLCJJbiBkZXIg
UmF1Y2hlcnBhdXNlIiwiRGlyZWt0IG5lYmVuIGlobSJdLCJmYWN0IjoiRXIgaGF0dGUgc3RhdHQgZGVyIERpZmZlcmVueiBkaWUg
R2VzYW10c3VtbWUgZ2VidWNodC4gRGVyIEhlZGdlZm9uZHMgaW4gZGVuIFVTQSBnYWIgZGFzIEdlbGQgYW0gbsOkY2hzdGVuIFRh
ZyB6dXLDvGNrLiJ9LHsiaWQiOjYwMywiY2F0IjoicGVpbmxpY2giLCJxIjoiV2FzIGVtcGZhaGxlbiBkw6RuaXNjaGUgw4RyenRl
IDIwMTMgaW4gZWluZW0gRmFjaGFydGlrZWwgw7xiZXIgUHVwc2UgaW0gRmx1Z3pldWc/IiwiYSI6WyJFaW5mYWNoIGxhdWZlbiBs
YXNzZW4iLCJOdXIgYXVmIGRlciBUb2lsZXR0ZSBwdXBzZW4iLCJWb3IgZGVtIEZsdWcgZmFzdGVuIiwiTnVyIGFtIEdhbmcgc2l0
emVuIl0sImZhY3QiOiJadXLDvGNraGFsdGVuIHNlaSB1bmFuZ2VuZWhtIHVuZCB1bmdlc3VuZC4gRsO8ciBhbGxlIGFuZGVyZW4g
YW4gQm9yZCBzY2hsdWdlbiBzaWUgU2l0enBvbHN0ZXIgbWl0IEFrdGl2a29obGUgdm9yLCBkaWUgZGVuIEdlcnVjaCBzY2hsdWNr
ZW4uIFRpdGVsOiBGbGF0dWxlbmNlIG9uIGFpcnBsYW5lcyDigJMganVzdCBsZXQgaXQgZ28uIn0seyJpZCI6NjA0LCJjYXQiOiJw
ZWlubGljaCIsInEiOiJXYXMgYmVkZXV0ZXQgZGVyIE5hbWUgZGVzIElLRUEtS2luZGVyYXJiZWl0c3Rpc2NocyDigJ5GQVJURlVM
TOKAnCBhdWYgU2Nod2VkaXNjaD8iLCJhIjpbIkZsb3R0LCBzY2h3dW5ndm9sbCIsIlZvbGxlciBQdXBzZSIsIktpbmRlcmxlaWNo
dCIsIkZ1cmNodGxvcyJdLCJmYWN0Ijoi4oCeRmFydOKAnCBoZWnDn3QgYXVmIFNjaHdlZGlzY2ggVGVtcG8g4oCTIGVpbmUg4oCe
ZmFydGthbWVyYeKAnCBpc3QgZWluIEJsaXR6ZXIuIERlbiBUaXNjaCBnYWIgZXMgdW0gMjAwNCwgaW0gRW5nbGlzY2hlbiBzb3Jn
dCBkZXIgTmFtZSBiaXMgaGV1dGUgZsO8ciBHZWzDpGNodGVyLiJ9LHsiaWQiOjYwNSwiY2F0IjoicGVpbmxpY2giLCJxIjoiV2Vs
Y2hlIFBhbm5lIGJlaSBlaW5lciBTdXBlci1Cb3dsLUhhbGJ6ZWl0c2hvdyAoMjAwNCkgZ2lsdCBhbHMgZWluIEFuc3Rvw58gZsO8
ciBkaWUgR3LDvG5kdW5nIHZvbiBZb3VUdWJlPyIsImEiOlsiSmFuZXQgSmFja3NvbnMgYmxhbmtlIEJydXN0IiwiRWluIFPDpG5n
ZXIsIGRlbSBkaWUgSG9zZSByaXNzIiwiRWluIFBsYXliYWNrLCBkYXMgaMOkbmdlbiBibGllYiIsIkVpbiBNYXNrb3R0Y2hlbiwg
ZGFzIHVta2lwcHRlIl0sImZhY3QiOiJZb3VUdWJlLU1pdGdyw7xuZGVyIEphd2VkIEthcmltIHNhZ3RlLCBlciBoYWJlIGRhcyBW
aWRlbyBkYW5hY2ggaW0gTmV0eiBuaWNodCBmaW5kZW4ga8O2bm5lbiDigJMgZ2VuYXUgd2llIENsaXBzIHZvbSBUc3VuYW1pIDIw
MDQuIERhcyBicmFjaHRlIGlobiBhdWYgZGllIElkZWUuIn0seyJpZCI6NjA2LCJjYXQiOiJwZWlubGljaCIsInEiOiJXYXJ1bSBn
aW5nIDE5OTkgZGllIE5BU0EtU29uZGUg4oCeTWFycyBDbGltYXRlIE9yYml0ZXLigJwgdmVybG9yZW4/IiwiYSI6WyJad2VpIFRl
YW1zIG51dHp0ZW4gYW5kZXJlIE1hw59laW5oZWl0ZW4iLCJFaW4gUHJha3Rpa2FudCB6b2cgZGVuIFN0ZWNrZXIiLCJFaW4gVmly
dXMgaW0gQm9yZGNvbXB1dGVyIiwiU2llIGZsb2cgaW4gZWluZW4gTWV0ZW9yaXRlbnNjaHdhcm0iXSwiZmFjdCI6IkVpbmUgU29m
dHdhcmUgbGllZmVydGUgV2VydGUgaW4gUGZ1bmQtU2VrdW5kZW4sIGRpZSBOQVNBIGVyd2FydGV0ZSBOZXd0b24tU2VrdW5kZW4u
IERpZSBTb25kZSBrYW0gZGVtIE1hcnMgdmllbCB6dSBuYWgg4oCTIHVuZCB3YXIgd2VnLiJ9LHsiaWQiOjYwNywiY2F0IjoicGVp
bmxpY2giLCJxIjoiV2FydW0gaXN0IGRlciBTY2hpZWZlIFR1cm0gdm9uIFBpc2Egc2NoaWVmPyIsImEiOlsiRGVyIEJvZGVuIGlz
dCB6dSB3ZWljaCIsIkVyIHd1cmRlIGFic2ljaHRsaWNoIHNjaGllZiBnZWJhdXQiLCJFaW4gRXJkYmViZW4gaGF0IGlobiB2ZXJz
Y2hvYmVuIiwiRGllIEJhdWFyYmVpdGVyIHdhcmVuIGJldHJ1bmtlbiJdLCJmYWN0IjoiRXIgbmVpZ3RlIHNpY2ggc2Nob24gd8Ok
aHJlbmQgZGVzIEJhdXMgaW0gMTIuIEphaHJodW5kZXJ0IOKAkyBhdWYgbnVyIGRyZWkgTWV0ZXJuIEZ1bmRhbWVudCBpbiB3ZWlj
aGVtIEJvZGVuLiBEaWUgb2JlcmVuIFN0b2Nrd2Vya2UgYmF1dGUgbWFuIGRlc2hhbGIgbGVpY2h0IGtydW1tLCB1bSBlcyBhdXN6
dWdsZWljaGVuLiJ9LHsiaWQiOjYwOCwiY2F0IjoicGVpbmxpY2giLCJxIjoiV2FzIHBhc3NpZXJ0ZSAyMDEyIG1pdCBlaW5lbSBh
bHRlbiBKZXN1cy1CaWxkIGluIGVpbmVyIEtpcmNoZSBkZXIgc3BhbmlzY2hlbiBLbGVpbnN0YWR0IEJvcmphPyIsImEiOlsiRWlu
ZSBSZW50bmVyaW4g4oCecmVzdGF1cmllcnRl4oCcIGVzIiwiRXMgd3VyZGUgZsO8ciBNaWxsaW9uZW4gdmVya2F1ZnQiLCJFcyB3
dXJkZSBhbHMgRsOkbHNjaHVuZyBlbnRsYXJ2dCIsIkVpbiBCbGl0eiBicmFubnRlIGVpbiBIZXJ6IGhpbmVpbiJdLCJmYWN0Ijoi
RGFzIEVyZ2VibmlzIHd1cmRlIGFscyDigJ5BZmZlbi1KZXN1c+KAnCB3ZWx0YmVyw7xobXQuIEhldXRlIGtvbW1lbiBUb3VyaXN0
ZW4gZXh0cmEgZGVzd2VnZW4gbmFjaCBCb3JqYSDigJMgdW5kIHphaGxlbiBFaW50cml0dC4ifSx7ImlkIjo2MDksImNhdCI6InBl
aW5saWNoIiwicSI6IldlbGNoZXMgVGllciB3aXJkIGF1w59lciBkZW0gTWVuc2NoZW4gdm9yIFNjaGFtIHJvdD8iLCJhIjpbIktl
aW5zIOKAkyBkYXMga2FubiBudXIgZGVyIE1lbnNjaCIsIkRlciBTY2hpbXBhbnNlIiwiRGVyIFBhdmlhbiIsIkRhcyBIYXVzc2No
d2VpbiJdLCJmYWN0IjoiU2Nob24gQ2hhcmxlcyBEYXJ3aW4gbmFubnRlIGRhcyBFcnLDtnRlbiBkZW4gbWVuc2NobGljaHN0ZW4g
YWxsZXIgQXVzZHLDvGNrZS4gRGVyIGtuYWxscm90ZSBQbyB2b24gUGF2aWFuLVdlaWJjaGVuIGhhdCDDvGJyaWdlbnMgbmljaHRz
IG1pdCBTY2hhbSB6dSB0dW4uIn0seyJpZCI6NjEwLCJjYXQiOiJwZWlubGljaCIsInEiOiJXYXJ1bSBtdXNzdGUgMTk4MyBlaW5l
IEJvZWluZyA3Njcgdm9uIEFpciBDYW5hZGEgbWl0IGxlZXJlbiBUYW5rcyBpbSBHbGVpdGZsdWcgbGFuZGVuPyIsImEiOlsiTWFu
IGhhdHRlIFBmdW5kIHVuZCBLaWxvIHZlcndlY2hzZWx0IiwiRGVyIFRhbmt3YXJ0IHN0cmVpa3RlIiwiRGVyIFBpbG90IHdvbGx0
ZSBlcyBtYWwgYXVzcHJvYmllcmVuIiwiRWluIFZvZ2VsIGhhdHRlIGVpbiBMZWNrIGdlcGlja3QiXSwiZmFjdCI6IkVzIHdhciBu
dXIga25hcHAgZGllIEjDpGxmdGUgZGVzIG7DtnRpZ2VuIFNwcml0cyBhbiBCb3JkLiBEaWUgUGlsb3RlbiBzZWdlbHRlbiBkZW4g
SmV0IGF1ZiBlaW5lbiBhbHRlbiBNaWxpdMOkcmZsdWdwbGF0eiBpbiBHaW1saSDigJMgd28gZ2VyYWRlIGVpbiBGYW1pbGllbi1L
YXJ0cmVubmVuIGxpZWYuIEFsbGUgw7xiZXJsZWJ0ZW4uIn0seyJpZCI6NjExLCJjYXQiOiJwZWlubGljaCIsInEiOiJXaWUgb2Z0
IHdhciBkYXMgTHVmdGJpbGQgdm9uIEJhcmJyYSBTdHJlaXNhbmRzIFZpbGxhIHZvciBpaHJlciBLbGFnZSAoMjAwMykgaGVydW50
ZXJnZWxhZGVuIHdvcmRlbj8iLCJhIjpbIlNlY2hzbWFsIiwiUnVuZCA0MjAuMDAwLW1hbCIsIlJ1bmQgNi4wMDAtbWFsIiwiTm9j
aCBuaWUg4oCTIGVzIHdhciBqYSBnZWhlaW0iXSwiZmFjdCI6IlNlY2hzbWFsIOKAkyB6d2VpIGRhdm9uIHdhcmVuIGlocmUgZWln
ZW5lbiBBbnfDpGx0ZS4gRHVyY2ggZGllIEtsYWdlIHd1cmRlIGRhcyBCaWxkIGVyc3QgYmVyw7xobXQ6IEltIE1vbmF0IGRhbmFj
aCBiZXN1Y2h0ZW4gw7xiZXIgNDIwLjAwMCBNZW5zY2hlbiBkaWUgU2VpdGUuIFNlaXRkZW0gc3ByaWNodCBtYW4gdm9tIFN0cmVp
c2FuZC1FZmZla3QuIn0seyJpZCI6NjEyLCJjYXQiOiJwZWlubGljaCIsInEiOiJXYXJ1bSBoZWnDn3QgZGVyIEdlbMOkbmRld2Fn
ZW4gTWl0c3ViaXNoaSBQYWplcm8gaW4gc3BhbmlzY2hzcHJhY2hpZ2VuIEzDpG5kZXJuIOKAnk1vbnRlcm/igJw/IiwiYSI6WyLi
gJ5QYWplcm/igJwgaXN0IGRvcnQgZWluIGRlcmJlcyBTY2hpbXBmd29ydCIsIkVpbiBQYWplcm8gaXN0IGRvcnQgZWluIEVzZWwi
LCJEZXIgTmFtZSB3YXIgc2Nob24gdmVyZ2ViZW4iLCJXZWlsIGRlciBLw7ZuaWcgc28gaGllw58iXSwiZmFjdCI6IuKAnlBhamVy
b+KAnCBiZWRldXRldCBpbiB2aWVsZW4gc3BhbmlzY2hzcHJhY2hpZ2VuIEzDpG5kZXJuIHVuZ2Vmw6RociDigJ5XaWNoc2Vy4oCc
LiBCZW5hbm50IHdhciBkYXMgQXV0byBlaWdlbnRsaWNoIG5hY2ggZWluZXIgc8O8ZGFtZXJpa2FuaXNjaGVuIFdpbGRrYXR6ZS4i
fSx7ImlkIjo2MTMsImNhdCI6InBlaW5saWNoIiwicSI6IldhcnVtIGhpZcOfIGRlciBTcG9ydHdhZ2VuIFRveW90YSBNUjIgaW4g
RnJhbmtyZWljaCBudXIg4oCeTVLigJw/IiwiYSI6WyLigJ5NUjLigJwga2xpbmd0IGRvcnQgd2llIGVpbiBTY2hpbXBmd29ydCIs
IkRpZSAyIGdpbHQgZG9ydCBhbHMgVW5nbMO8Y2tzemFobCIsIlBldWdlb3QgaGF0dGUgZGVuIE5hbWVuIGdlc2Now7x0enQiLCJG
cmFuem9zZW4gesOkaGxlbiBuaWNodCBiaXMgMiJdLCJmYWN0IjoiRnJhbnrDtnNpc2NoIGF1c2dlc3Byb2NoZW4ga2xpbmd0IOKA
nk0tUi1kZXV44oCcIHdpZSDigJ5tZXJkZXV44oCcIOKAkyBzbyB2aWVsIHdpZSDigJ5iZXNjaGlzc2Vu4oCcIG9kZXIg4oCeUm90
emzDtmZmZWzigJwuIn0seyJpZCI6NjE0LCJjYXQiOiJwZWlubGljaCIsInEiOiJNaXQgd2VsY2hlbSBFcmdlYm5pcyB2ZXJsb3Ig
R2FzdGdlYmVyIEJyYXNpbGllbiBkYXMgV00tSGFsYmZpbmFsZSAyMDE0IGdlZ2VuIERldXRzY2hsYW5kPyIsImEiOlsiMTo3Iiwi
MDozIiwiMjo1IiwiMDoxMCJdLCJmYWN0IjoiTmFjaCAyOSBNaW51dGVuIHN0YW5kIGVzIHNjaG9uIDA6NSDigJMgdmllciBUb3Jl
IGZpZWxlbiBpbm5lcmhhbGIgdm9uIHNlY2hzIE1pbnV0ZW4uIEluIEJyYXNpbGllbiBoZWnDn3QgZGFzIFNwaWVsIGJpcyBoZXV0
ZSDigJ5NaW5laXJhw6dv4oCcLiJ9LHsiaWQiOjYxNSwiY2F0IjoicGVpbmxpY2giLCJxIjoiV2FzIG1hY2h0ZSBUb20gQ3J1aXNl
IDIwMDUgaW4gZGVyIFRhbGtzaG93IHZvbiBPcHJhaCBXaW5mcmV5PyIsImEiOlsiRXIgaMO8cGZ0ZSB2ZXJsaWVidCBhdWYgaWhy
ZW0gU29mYSBoZXJ1bSIsIkVyIHNjaGxpZWYgZWluIiwiRXIgbWFjaHRlIE9wcmFoIGVpbmVuIEFudHJhZyIsIkVyIHdlaW50ZSB3
ZWdlbiBzZWluZXMgSHVuZGVzIl0sImZhY3QiOiJFciBzY2h3w6RybXRlIHZvbiBzZWluZXIgbmV1ZW4gTGllYmUgS2F0aWUgSG9s
bWVzIHVuZCBzcHJhbmcgZGFiZWkgYXVmIGRpZSBDb3VjaC4gRGllIFN6ZW5lIHd1cmRlIGVuZGxvcyBwYXJvZGllcnQuIn0seyJp
ZCI6NjE2LCJjYXQiOiJwZWlubGljaCIsInEiOiJXZWxjaGVzIFdvcnQgZmVobHRlIDE2MzEgaW4gZWluZXIgZW5nbGlzY2hlbiBC
aWJlbCBiZWltIEdlYm90IMO8YmVyIGRlbiBFaGVicnVjaD8iLCJhIjpbIuKAnm5pY2h04oCcIiwi4oCeRWhl4oCcIiwi4oCeR290
dOKAnCIsIuKAnk5hY2hiYXLigJwiXSwiZmFjdCI6IkRhIHN0YW5kOiDigJ5EdSBzb2xsc3QgZWhlYnJlY2hlbi7igJwgRGllIERy
dWNrZXIgbXVzc3RlbiAzMDAgUGZ1bmQgU3RyYWZlIHphaGxlbiwgZGllIG1laXN0ZW4gRXhlbXBsYXJlIHd1cmRlbiB2ZXJuaWNo
dGV0LiBIZXV0ZSBoZWnDn3Qgc2llIOKAnldpY2tlZCBCaWJsZeKAnCDigJMgZGllIHPDvG5kaWdlIEJpYmVsLiJ9LHsiaWQiOjYx
NywiY2F0IjoicGVpbmxpY2giLCJxIjoiV2VsY2hlbiBOYW1lbiB3w6RobHRlbiBJbnRlcm5ldC1OdXR6ZXIgMjAxNiBpbiBlaW5l
ciBvZmZpemllbGxlbiBBYnN0aW1tdW5nIGbDvHIgZWluIGJyaXRpc2NoZXMgRm9yc2NodW5nc3NjaGlmZj8iLCJhIjpbIkJvYXR5
IE1jQm9hdGZhY2UiLCJTaXIgRGF2aWQgQXR0ZW5ib3JvdWdoIiwiQ2FwdGFpbiBJZ2xvIiwiVGl0YW5pYyAyIl0sImZhY3QiOiJE
YXMgU2NoaWZmIHd1cmRlIGRhbm4gZG9jaCBuYWNoIE5hdHVyZmlsbWVyIFNpciBEYXZpZCBBdHRlbmJvcm91Z2ggYmVuYW5udC4g
QWxzIFRyb3N0IGhlacOfdCBlaW4ga2xlaW5lcyBUYXVjaGJvb3QgYW4gQm9yZCBCb2F0eSBNY0JvYXRmYWNlLiJ9LHsiaWQiOjYx
OCwiY2F0IjoicGVpbmxpY2giLCJxIjoiV2FzIHBhc3NpZXJ0ZSAyMDE5IGJlaSBkZXIgVm9yc3RlbGx1bmcgZGVzIFRlc2xhIEN5
YmVydHJ1Y2sgbWl0IGRlbiDigJ51bnplcmJyZWNobGljaGVu4oCcIFNjaGVpYmVuPyIsImEiOlsiU2llIHplcnNwcmFuZ2VuIGJl
aW0gS3VnZWx3dXJmIiwiRWxvbiBNdXNrIHNwZXJydGUgc2ljaCBhdXMiLCJEZXIgV2FnZW4gcm9sbHRlIHZvbiBkZXIgQsO8aG5l
IiwiRGllIFTDvHJlbiBnaW5nZW4gbmljaHQgYXVmIl0sImZhY3QiOiJEZXNpZ25lciBGcmFueiB2b24gSG9semhhdXNlbiB3YXJm
IGVpbmUgTWV0YWxsa3VnZWwg4oCTIGJlaWRlIFNlaXRlbnNjaGVpYmVuIGJla2FtZW4gUmlzc2UuIEVsb24gTXVzayBtZWludGUg
dHJvY2tlbjogSW1tZXJoaW4gaXN0IHNpZSBuaWNodCBkdXJjaGdlZ2FuZ2VuLiJ9LHsiaWQiOjYxOSwiY2F0IjoicGVpbmxpY2gi
LCJxIjoiV29yYW4gc3RhcmIgZGVyIEFzdHJvbm9tIFR5Y2hvIEJyYWhlIDE2MDEgbGF1dCDDnGJlcmxpZWZlcnVuZz8iLCJhIjpb
IkVyIHZlcmtuaWZmIHNpY2ggZGFzIFBpbmtlbG4iLCJFciBmaWVsIHZvbSBUZWxlc2tvcCIsIkVyIHZlcnNjaGx1Y2t0ZSBlaW5l
IEdyw6R0ZSIsIlNlaW4gRWxjaCBzY2h1YnN0ZSBpaG4gZGllIFRyZXBwZSBydW50ZXIiXSwiZmFjdCI6IkJlaW0gRmVzdGVzc2Vu
IGJsaWViIGVyIGF1cyBIw7ZmbGljaGtlaXQgc2l0emVuIHVuZCBzdGFyYiBlbGYgVGFnZSBzcMOkdGVyLCB2ZXJtdXRsaWNoIGFu
IGVpbmVtIEJsYXNlbmxlaWRlbi4gU2VpbiB6YWhtZXIgRWxjaCBzdGFyYiDDvGJyaWdlbnMgbmFjaCB6dSB2aWVsIEJpZXIg4oCT
IGF1ZiBlaW5lciBUcmVwcGUuIn0seyJpZCI6NjIwLCJjYXQiOiJwZWlubGljaCIsInEiOiJXZWxjaGVuIFNhdHogc2FndGUgZWlu
IHRleGFuaXNjaGVyIEFud2FsdCAyMDIxIGluIGVpbmVyIFZpZGVvLUdlcmljaHRzdmVyaGFuZGx1bmcsIHdlaWwgZWluIEZpbHRl
ciBhbiB3YXI/IiwiYSI6WyLigJ5JY2ggYmluIGtlaW5lIEthdHpl4oCcIiwi4oCeSWNoIGJpbiBrZWluIEh1bmTigJwiLCLigJ5J
Y2ggYmluIGtlaW4gRWluaG9ybuKAnCIsIuKAnkljaCBiaW4ga2VpbiBUb2FzdGVy4oCcIl0sImZhY3QiOiJSb2QgUG9udG9uIGVy
c2NoaWVuIGFscyBLw6R0emNoZW4gbWl0IGdyb8OfZW4gQXVnZW4gdW5kIGJla2FtIGRlbiBGaWx0ZXIgbmljaHQgd2VnIOKAkyBl
ciBzYcOfIGFtIENvbXB1dGVyIHNlaW5lciBTZWtyZXTDpHJpbi4gRGVyIFJpY2h0ZXIgaGFsZiBpaG0sIGRhcyBWaWRlbyBnaW5n
IHVtIGRpZSBXZWx0LiJ9LHsiaWQiOjQyOSwiY2F0IjoicGFydHkiLCJxIjoiV2FzIHBhc3NpZXJ0IG1pdCBUb25pYyBXYXRlciB1
bnRlciBTY2h3YXJ6bGljaHQ/IiwiYSI6WyJFcyBsZXVjaHRldCBibGF1IiwiRXMgZsOkcmJ0IHNpY2ggcm90IiwiRXMgc3BydWRl
bHQgc3TDpHJrZXIiLCJFcyB3aXJkIHp1IEdpbiJdLCJmYWN0IjoiRGFzIGVudGhhbHRlbmUgQ2hpbmluIGxldWNodGV0IHVudGVy
IFVWLUxpY2h0IOKAkyBlaW4gR2luIFRvbmljIGltIENsdWIgZ2zDvGh0IGFsc28uIENoaW5pbiB3dXJkZSBmcsO8aGVyIGFscyBN
aXR0ZWwgZ2VnZW4gTWFsYXJpYSBlaW5nZXNldHp0LiJ9LHsiaWQiOjcwMSwiY2F0IjoicGFydHkiLCJxIjoiV2llIHZpZWxlIE1h
w58gQmllciB3ZXJkZW4gYXVmIGRlbSBNw7xuY2huZXIgT2t0b2JlcmZlc3QgdW5nZWbDpGhyIGdldHJ1bmtlbj8iLCJhIjpbIlJ1
bmQgNiBiaXMgNyBNaWxsaW9uZW4iLCJSdW5kIDYwMC4wMDAiLCJSdW5kIDYwIE1pbGxpb25lbiIsIlJ1bmQgNzAuMDAwIl0sImZh
Y3QiOiJadWxldHp0IHdhcmVuIGVzIHBybyBXaWVzbiBydW5kIDYsNSBiaXMgNyBNaWxsaW9uZW4gTWHDnyDigJMgYmVpIGV0d2Eg
ZWJlbnNvIHZpZWxlbiBCZXN1Y2hlcm4uIEltIFNjaG5pdHQgYWxzbyBncm9iIGVpbmUgTWHDnyBwcm8gR2FzdC4ifSx7ImlkIjo3
MDIsImNhdCI6InBhcnR5IiwicSI6IuKAnkJpZXIgYXVmIFdlaW4sIGRhcyBsYXNzIHNlaW7igJw/IFdhcyB6ZWlndGUgZWluZSBT
dHVkaWUgKDIwMTkpIHp1ciBSZWloZW5mb2xnZT8iLCJhIjpbIkRpZSBSZWloZW5mb2xnZSBpc3QgZWdhbCIsIkJpZXIgenVlcnN0
IGlzdCBiZXNzZXIiLCJXZWluIHp1ZXJzdCBpc3QgYmVzc2VyIiwiQWJ3ZWNoc2VsbmQgaXN0IGFtIGJlc3RlbiJdLCJmYWN0Ijoi
QW0gS2F0ZXIgw6RuZGVydGUgZGllIFJlaWhlbmZvbGdlIG5pY2h0cy4gQW0gYmVzdGVuIHNhZ3RlbiBFcmJyZWNoZW4gdW5kIGRh
cyBHZWbDvGhsLCBiZXRydW5rZW4genUgc2VpbiwgZGVuIEthdGVyIHZvcmF1cy4gR2V0ZXN0ZXQgd3VyZGUgbWl0IDkwIEZyZWl3
aWxsaWdlbi4ifSx7ImlkIjo3MDMsImNhdCI6InBhcnR5IiwicSI6IldhcyB6ZWlndGUgZGllIFN0dWRpZSDigJ5CZWF1dHkgaXMg
aW4gdGhlIGV5ZSBvZiB0aGUgYmVlciBob2xkZXLigJwgKElnLU5vYmVscHJlaXMgMjAxMyk/IiwiYSI6WyJHZWbDvGhsdCBCZXRy
dW5rZW5lIGZpbmRlbiBzaWNoIHNjaMO2bmVyIiwiQmllciBtYWNodCBzY2hsYW5rZXIiLCJCZXRydW5rZW5lIGZsaXJ0ZW4gZGV1
dGxpY2ggZXJmb2xncmVpY2hlciIsIk1pdCBCaWVyIHRhbnp0IG1hbiBiZXNzZXIiXSwiZmFjdCI6IlNjaG9uIHdlciBudXIgZ2xh
dWJ0ZSwgQWxrb2hvbCBnZXRydW5rZW4genUgaGFiZW4sIGJld2VydGV0ZSBzaWNoIHNlbGJzdCBhbHMgYXR0cmFrdGl2ZXIuIE9i
IHdpcmtsaWNoIEFsa29ob2wgaW0gR2xhcyB3YXIsIHNwaWVsdGUgZGFmw7xyIGtlaW5lIFJvbGxlLiJ9LHsiaWQiOjcwNCwiY2F0
IjoicGFydHkiLCJxIjoiV2llIHZpZWxlIEJsw6RzY2hlbiBzdGVpZ2VuIHVuZ2Vmw6RociBhdXMgZWluZW0gR2xhcyBDaGFtcGFn
bmVyIGF1Zj8iLCJhIjpbIlJ1bmQgMSBNaWxsaW9uIiwiUnVuZCAxLjAwMCIsIlJ1bmQgMTAwIE1pbGxpb25lbiIsIkdlbmF1IDQu
NzExIl0sImZhY3QiOiJEYXMgYmVyZWNobmV0ZSBkZXIgZnJhbnrDtnNpc2NoZSBDaGFtcGFnbmVyLUZvcnNjaGVyIEfDqXJhcmQg
TGlnZXItQmVsYWlyICgyMDE0KS4gRGllIG9mdCBnZW5hbm50ZW4gMTUgTWlsbGlvbmVuIHNpbmQgZGV1dGxpY2ggenUgaG9jaC4i
fSx7ImlkIjo3MDUsImNhdCI6InBhcnR5IiwicSI6IldhcnVtIGtyaWVndCBtYW4gbmFjaCBBbGtvaG9sIG9mdCBIZWnDn2h1bmdl
ciBhdWYgRMO2bmVyICYgQ28uPyIsImEiOlsiQWxrb2hvbCB3ZWNrdCBIdW5nZXItTmVydmVuemVsbGVuIiwiRGVyIE1hZ2VuIHdp
cmQgZHVyY2ggQWxrb2hvbCBncsO2w59lciIsIkFsa29ob2wgdmVyYnJlbm50IGV4dHJlbSB2aWVsIEVuZXJnaWUiLCJXZWdlbiBk
ZXMgU2FsemVzIGltIEJpZXIiXSwiZmFjdCI6IkJlaSBNw6R1c2VuICgyMDE3KSBmZXVlcnRlbiB1bnRlciBBbGtvaG9sIGJlc3Rp
bW10ZSBIdW5nZXItTmV1cm9uZW4gaW0gR2VoaXJuIOKAkyB3aWUgYmVpIGVjaHRlbSBIdW5nZXIuIEJlaW0gTWVuc2NoZW4gdmVy
bXV0ZXQgbWFuIMOEaG5saWNoZXMuIn0seyJpZCI6NzA2LCJjYXQiOiJwYXJ0eSIsInEiOiJXb25hY2ggaXN0IGRlciBLYXRlciBs
YXV0IGVpbmVyIFVTLVN0dWRpZSAoMjAxMCkgYmVpIGdsZWljaGVyIEFsa29ob2xtZW5nZSBzY2hsaW1tZXI/IiwiYSI6WyJOYWNo
IEJvdXJib24tV2hpc2tleSIsIk5hY2ggV29ka2EiLCJLZWluIFVudGVyc2NoaWVkIiwiTmFjaCBkZW0gUGxhY2Viby1EcmluayJd
LCJmYWN0IjoiRHVua2xlIEdldHLDpG5rZSBlbnRoYWx0ZW4gbWVociBCZWdsZWl0c3RvZmZlLCBkaWUgZGVuIEthdGVyIHZlcnN0
w6Rya2VuIGvDtm5uZW4uIEFtIHdpY2h0aWdzdGVuIGJsZWlidCBhYmVyIGRpZSBNZW5nZSDigJMgYXVjaCBuYWNoIFdvZGthIGdh
YiBlcyBvcmRlbnRsaWNoIEthdGVyLiJ9LHsiaWQiOjcwNywiY2F0IjoicGFydHkiLCJxIjoiV2llIHZpZWwgUHJvbWlsbGUgYmF1
dCBkZXIgS8O2cnBlciBwcm8gU3R1bmRlIHVuZ2Vmw6RociBhYj8iLCJhIjpbIkV0d2EgMCwxIGJpcyAwLDIiLCJFdHdhIDEiLCJF
dHdhIDAsNSIsIk1pdCBLYWZmZWUgZG9wcGVsdCBzbyB2aWVsIl0sImZhY3QiOiJLYWZmZWUsIGthbHRlIER1c2NoZW4gb2RlciBT
cG9ydCBiZXNjaGxldW5pZ2VuIGRhcyBuaWNodCDigJMgbnVyIFplaXQgaGlsZnQuIFdlciBuYWNodHMgbWl0IDIgUHJvbWlsbGUg
aW5zIEJldHQgZ2VodCwgaXN0IG1vcmdlbnMgb2Z0IG5vY2ggbmljaHQgZmFocnTDvGNodGlnLiJ9LHsiaWQiOjcwOCwiY2F0Ijoi
cGFydHkiLCJxIjoiV8Okcm10IGVpbiBTY2huYXBzIGJlaSBLw6RsdGU/IiwiYSI6WyJOZWluLCBpbSBHZWdlbnRlaWwiLCJKYSwg
ZXIgaGVpenQgdm9uIGlubmVuIiwiTnVyIEhvY2hwcm96ZW50aWdlciIsIk51ciwgd2VubiBpaG4gZWluIEJlcm5oYXJkaW5lciBi
cmluZ3QiXSwiZmFjdCI6IkFsa29ob2wgd2VpdGV0IGRpZSBHZWbDpMOfZSBpbiBkZXIgSGF1dCDigJMgZGFzIGbDvGhsdCBzaWNo
IHdhcm0gYW4sIGFiZXIgZGVyIEvDtnJwZXIgdmVybGllcnQgZGFkdXJjaCBtZWhyIFfDpHJtZS4gRGFzIFNjaG5hcHNmYXNzIGFt
IEJlcm5oYXJkaW5lci1IYWxzIGlzdCDDvGJyaWdlbnMgZGllIEVyZmluZHVuZyBlaW5lcyBNYWxlcnMuIn0seyJpZCI6NzA5LCJj
YXQiOiJwYXJ0eSIsInEiOiJXYXJ1bSBtdXNzIG1hbiBiZWltIEJpZXJ0cmlua2VuIHNvIG9mdCBhdWZzIEtsbz8iLCJhIjpbIkFs
a29ob2wgYnJlbXN0IGVpbiBXYXNzZXJzcGFyLUhvcm1vbiIsIkRpZSBCbGFzZSBzY2hydW1wZnQgZHVyY2ggQWxrb2hvbCIsIkJp
ZXIgZW50aMOkbHQgZWluIEFiZsO8aHJtaXR0ZWwiLCJXZWlsIG1hbiBzdMOkbmRpZyBkcmFuIGRlbmt0Il0sImZhY3QiOiJBbGtv
aG9sIGhlbW10IGRhcyBIb3Jtb24gQURILCBkYXMgc29uc3QgV2Fzc2VyIGltIEvDtnJwZXIgenVyw7xja2jDpGx0LiBEYXJ1bSBo
YXQgbWFuIGFtIG7DpGNoc3RlbiBNb3JnZW4gYXVjaCBzbyBlaW5lbiBCcmFuZC4ifSx7ImlkIjo3MTAsImNhdCI6InBhcnR5Iiwi
cSI6IldvaGVyIGtvbW10IGRhcyBXb3J0IOKAnkthdGVy4oCcIGbDvHIgZGVuIE1vcmdlbiBkYW5hY2g/IiwiYSI6WyJWZXJtdXRs
aWNoIHZvbiDigJ5LYXRhcnJo4oCcIiwiVm9uIHZlcmthdGVydGVuIEthdHplbiIsIlZvbiBLYWlzZXIgS2FybCBkZW0gR3Jvw59l
biIsIlZvbSBLYXRlcmZyw7xoc3TDvGNrIl0sImZhY3QiOiJTbyBlcmtsw6RyZW4gZXMgV8O2cnRlcmLDvGNoZXI6IFN0dWRlbnRl
biBpbSAxOS4gSmFocmh1bmRlcnQgbWFjaHRlbiBhdXMgZGVtIEthdGFycmggKFNjaG51cGZlbiwgVW53b2hsc2VpbikgZGVuIEth
dGVyLiBNaXQgS2F0emVuIGhhdCBlcyBuaWNodHMgenUgdHVuLiJ9LHsiaWQiOjcxMSwiY2F0IjoicGFydHkiLCJxIjoiSW4gd2Vs
Y2hlbSBMYW5kIHdpcmQgcHJvIEtvcGYgYW0gbWVpc3RlbiBCaWVyIGdldHJ1bmtlbj8iLCJhIjpbIlRzY2hlY2hpZW4iLCJEZXV0
c2NobGFuZCIsIklybGFuZCIsIkJlbGdpZW4iXSwiZmFjdCI6IkxhdXQgZGVyIGrDpGhybGljaGVuIFN0YXRpc3RpayBkZXIgQnJh
dWVyZWkgS2lyaW4gbGllZ2VuIGRpZSBUc2NoZWNoZW4gc2VpdCB2aWVsZW4gSmFocmVuIGFuIGRlciBTcGl0emUuIERhcyBQaWxz
IHN0YW1tdCBqYSBhdWNoIGF1cyBQaWxzZW4gKDE4NDIpLiJ9LHsiaWQiOjcxMiwiY2F0IjoicGFydHkiLCJxIjoiV2FzIGlzdCBk
YXMg4oCeRWlnZW5icmF1ZXItU3luZHJvbeKAnD8iLCJhIjpbIkRlciBEYXJtIGJyYXV0IHNlbGJzdCBBbGtvaG9sIiwiTWFuIGJy
YXV0IHp1IEhhdXNlIEJpZXIiLCJNYW4gdmVydHLDpGd0IG51ciBlaWdlbmVzIEJpZXIiLCJNYW4gcmllY2h0IHN0w6RuZGlnIG5h
Y2ggTWFseiJdLCJmYWN0IjoiQmVpIGRpZXNlciBzZWx0ZW5lbiBLcmFua2hlaXQgdmVyZ8OkcmVuIEhlZmVuIGltIERhcm0gS29o
bGVuaHlkcmF0ZSB6dSBBbGtvaG9sLiBCZXRyb2ZmZW5lIGvDtm5uZW4gYmV0cnVua2VuIHdlcmRlbiwgb2huZSBlaW5lbiBUcm9w
ZmVuIGdldHJ1bmtlbiB6dSBoYWJlbi4ifSx7ImlkIjo3MTMsImNhdCI6InBhcnR5IiwicSI6IkFiIHdpZSB2aWVsIFByb21pbGxl
IGlzdCBSYWRmYWhyZW4gaW4gRGV1dHNjaGxhbmQgYXVmIGplZGVuIEZhbGwgZWluZSBTdHJhZnRhdD8iLCJhIjpbIkFiIDEsNiBQ
cm9taWxsZSIsIkFiIDAsNSBQcm9taWxsZSIsIkFiIDAsOCBQcm9taWxsZSIsIk5pZSDigJMgZWluIEZhaHJyYWQgaXN0IGtlaW4g
QXV0byJdLCJmYWN0IjoiQWIgMSw2IFByb21pbGxlIGdpbHQgbWFuIGF1Y2ggYXVmIGRlbSBSYWQgYWxzIGFic29sdXQgZmFocnVu
dMO8Y2h0aWcg4oCTIGVzIGRyb2hlbiBTdHJhZnZlcmZhaHJlbiB1bmQgZWluZSBNUFUuIFdlciBzY2hvbiB2b3JoZXIgU2NobGFu
Z2VubGluaWVuIGbDpGhydCwga2FubiBhYiAwLDMgUHJvbWlsbGUgw4RyZ2VyIGJla29tbWVuLiJ9LHsiaWQiOjcxNCwiY2F0Ijoi
cGFydHkiLCJxIjoiV2llIHZpZWwgQWxrb2hvbCBkYXJmIOKAnmFsa29ob2xmcmVpZXPigJwgQmllciBpbiBEZXV0c2NobGFuZCBl
bnRoYWx0ZW4/IiwiYSI6WyJCaXMgenUgMCw1IFByb3plbnQiLCJHYXIga2VpbmVuIiwiQmlzIHp1IDIgUHJvemVudCIsIlNvIHZp
ZWwgd2llIGVpbiBSYWRsZXIiXSwiZmFjdCI6IkRhdm9uIHdpcmQgbWFuIHByYWt0aXNjaCBuaWNodCBiZXRydW5rZW4g4oCTIGF1
Y2ggcmVpZmUgRnLDvGNodGUgdW5kIFPDpGZ0ZSBlbnRoYWx0ZW4gb2Z0IHdpbnppZ2UgTWVuZ2VuIEFsa29ob2wuIFdlciB3aXJr
bGljaCBudWxsIHdpbGwsIGdyZWlmdCB6dSAwLDAgJS4ifSx7ImlkIjo3MTUsImNhdCI6InBhcnR5IiwicSI6Ik1hY2h0IEFic2lu
dGggSGFsbHV6aW5hdGlvbmVuPyIsImEiOlsiTmVpbiwgZGFzIGlzdCBlaW4gTXl0aG9zIiwiSmEsIHdlZ2VuIGRlcyBXZXJtdXRz
IiwiSmEsIGFiZXIgbnVyIG1pdCBadWNrZXIiLCJOdXIgZGVyIGdyw7xuZSJdLCJmYWN0IjoiRGVyIFdlcm11dC1TdG9mZiBUaHVq
b24gd2FyIGF1Y2ggZnLDvGhlciBtZWlzdCB2aWVsIHp1IGdlcmluZyBkb3NpZXJ0LiBEaWUg4oCeZ3LDvG5lIEZlZeKAnCBrYW0g
dm9yIGFsbGVtIHZvbSB2aWVsZW4gQWxrb2hvbCDigJMgb2Z0IHdlaXQgw7xiZXIgNTAgUHJvemVudC4ifSx7ImlkIjo3MTYsImNh
dCI6InBhcnR5IiwicSI6IldvaGVyIGhhdCBkZXIg4oCeQmFsbGVybWFubuKAnCBhdWYgTWFsbG9yY2Egc2VpbmVuIE5hbWVuPyIs
ImEiOlsiVm9tIFN0cmFuZGxva2FsIOKAnkJhbG5lYXJpbyA24oCcIiwiVm9uIGVpbmVtIFdpcnQgbmFtZW5zIEJhbGxlcm1hbm4i
LCJWb20gQmFsbGVybiBtaXQgQmllciIsIlZvbiBlaW5lbSBTY2hsYWdlciJdLCJmYWN0IjoiRGllIFN0cmFuZGJ1ZGVuIGFuIGRl
ciBQbGF5YSBkZSBQYWxtYSBzaW5kIGR1cmNobnVtbWVyaWVydC4gRGV1dHNjaGUgVXJsYXViZXIgbWFjaHRlbiBhdXMg4oCeQmFs
bmVhcmlv4oCcIGVpbmZhY2gg4oCeQmFsbGVybWFubuKAnC4ifSx7ImlkIjo3MTcsImNhdCI6InBhcnR5IiwicSI6IldhcnVtIGRy
ZWh0IHNpY2ggYWxsZXMsIHdlbm4gbWFuIGJldHJ1bmtlbiBpbSBCZXR0IGxpZWd0PyIsImEiOlsiRGFzIElubmVub2hyIHNwaW5u
dCIsIkRhcyBCZXR0IGRyZWh0IHNpY2ggd2lya2xpY2gg4oCTIEVyZHJvdGF0aW9uIiwiRGllIEF1Z2VuIHRyb2NrbmVuIGF1cyIs
IkRhcyBCbHV0IHNhY2t0IGluIGRpZSBGw7zDn2UiXSwiZmFjdCI6IkFsa29ob2wgZ2VsYW5ndCBpbiBkaWUgR2FsbGVydGthcHBl
biBpbSBJbm5lbm9ociB1bmQgdmVyw6RuZGVydCBpaHJlIERpY2h0ZS4gRGFzIE9ociBtZWxkZXQgZGFubiBlaW5lIERyZWh1bmcs
IGRpZSBlcyBnYXIgbmljaHQgZ2lidC4ifSx7ImlkIjo3MTgsImNhdCI6InBhcnR5IiwicSI6IkhpbGZ0IGVpbiDigJ5Lb250ZXJi
aWVy4oCcIGFtIE1vcmdlbiBnZWdlbiBkZW4gS2F0ZXI/IiwiYSI6WyJOZWluLCBlcyB2ZXJzY2hpZWJ0IGlobiBudXIiLCJKYSwg
ZWluIEJpZXIgYW0gTW9yZ2VuIGhlaWx0IGlobiBzb2ZvcnQiLCJOdXIgZWluIFJhZGxlciIsIk51ciB2b3IgMTAgVWhyIl0sImZh
Y3QiOiJFcyBrYW5uIGRlbiBLYXRlciBrdXJ6IGTDpG1wZmVuLCB3ZWlsIGRlciBLw7ZycGVyIHdpZWRlciBBbGtvaG9sIGJla29t
bXQg4oCTIGRhbmFjaCBrb21tdCBlciB1bXNvIGhlZnRpZ2VyIHp1csO8Y2suIFdpcmtsaWNoIGhlbGZlbiBudXIgWmVpdCwgV2Fz
c2VyIHVuZCBTY2hsYWYuIn0seyJpZCI6NzE5LCJjYXQiOiJwYXJ0eSIsInEiOiJXaWUgdmllbGUgS2Fsb3JpZW4gaGF0IGVpbmUg
TWHDnyBCaWVyIHVuZ2Vmw6Rocj8iLCJhIjpbIlJ1bmQgNDMwIGtjYWwiLCJSdW5kIDQzIGtjYWwiLCJSdW5kIDEuNTAwIGtjYWwi
LCJOdWxsIOKAkyBpc3QgamEgZmzDvHNzaWciXSwiZmFjdCI6IkVpbiBMaXRlciBub3JtYWxlcyBCaWVyIGhhdCBldHdhIDQwMCBi
aXMgNDUwIGtjYWwg4oCTIHJ1bmQgZWluIEbDvG5mdGVsIGRlcyBUYWdlc2JlZGFyZnMuIERpZSBCcmV6biBkYXp1IGtvbW10IG5v
Y2ggb2JlbmRyYXVmLiJ9LHsiaWQiOjgwMSwiY2F0IjoidW1mcmFnZSIsInEiOiJXaWUgdmllbGUgZGV1dHNjaGUgTcOkbm5lciBw
aW5rZWxuIGxhdXQgWW91R292ICgyMDIzKSBqZWRlcyBNYWwgaW0gU2l0emVuPyIsImEiOlsiUnVuZCA0MCAlIiwiUnVuZCAxMCAl
IiwiUnVuZCA3MCAlIiwiS2VpbmVyIOKAkyBlY2h0ZSBNw6RubmVyIHN0ZWhlbiJdLCJmYWN0IjoiRGFtaXQgbGFnIERldXRzY2hs
YW5kIGltIFZlcmdsZWljaCB2b24gMTMgTMOkbmRlcm4ga2xhciB2b3JuIOKAkyBpbiBBdXN0cmFsaWVuIHdhcmVuIGVzIDI1IFBy
b3plbnQuIE51ciBldHdhIGplZGVyIHplaG50ZSBkZXV0c2NoZSBNYW5uIHNldHp0IHNpY2ggbmllIGhpbi4ifSx7ImlkIjo4MDIs
ImNhdCI6InVtZnJhZ2UiLCJxIjoiV2llIHZpZWxlIEVyd2FjaHNlbmUgZ2FiZW4gaW4gZWluZXIgVVMtVW1mcmFnZSAoMTk5NSkg
enUsIGluIGRlciBOYXNlIHp1IGJvaHJlbj8iLCJhIjpbIjkxICUiLCJSdW5kIDI1ICUiLCJSdW5kIDUwICUiLCJLZWluZXIg4oCT
IGFuZ2VibGljaCJdLCJmYWN0IjoiRHJlaSBWaWVydGVsIGdsYXVidGVuLCBkYXNzIGVzIGZhc3QgamVkZXIgdHV0LiBVbmQgZ3V0
IDEgUHJvemVudCBib2hydGUgbmFjaCBlaWdlbmVyIEF1c3NhZ2UgbWluZGVzdGVucyBlaW5tYWwgcHJvIFN0dW5kZS4ifSx7Imlk
Ijo4MDMsImNhdCI6InVtZnJhZ2UiLCJxIjoiV2llIHZpZWxlIE3DpG5uZXIgZ2FiZW4gaW4gZWluZXIgVVMtU3R1ZGllICgyMDEw
KSB6dSwgc2Nob24gbWFsIGVpbmVuIE9yZ2FzbXVzIHZvcmdldMOkdXNjaHQgenUgaGFiZW4/IiwiYSI6WyJHdXQgamVkZXIgVmll
cnRlIiwiS2VpbmVyIOKAkyBnZWh0IGphIGdhciBuaWNodCIsIlJ1bmQgamVkZXIgSHVuZGVydHN0ZSIsIlJ1bmQgamVkZXIgWndl
aXRlIl0sImZhY3QiOiJFcyB3YXJlbiAyOCBQcm96ZW50IGRlciBNw6RubmVyIOKAkyB1bmQgNjcgUHJvemVudCBkZXIgRnJhdWVu
LiBCZWZyYWd0IHd1cmRlbiBVUy1TdHVkaWVyZW5kZSBtaXQgU2V4LUVyZmFocnVuZy4ifSx7ImlkIjo4MDQsImNhdCI6InVtZnJh
Z2UiLCJxIjoiV2llIG9mdCBkZW5rZW4ganVuZ2UgTcOkbm5lciBsYXV0IGVpbmVyIFN0dWRpZSBtaXQgS2xpY2stWsOkaGxlcm4g
dW5nZWbDpGhyIHBybyBUYWcgYW4gU2V4PyIsImEiOlsiRXR3YSAxOS1tYWwiLCJBbGxlIDcgU2VrdW5kZW4iLCJFdHdhIDItbWFs
IiwiRXR3YSAyMDAtbWFsIl0sImZhY3QiOiJEaWUgU3R1ZGllcmVuZGVuIGRyw7xja3RlbiBiZWkgamVkZW0gR2VkYW5rZW4gYXVm
IGVpbmVuIFrDpGhsZXIgKE9oaW8sIDIwMTEpLiBEaWUgRnJhdWVuIGthbWVuIGF1ZiBldHdhIDEwLiBEaWUg4oCeYWxsZSA3IFNl
a3VuZGVu4oCcLVJlZ2VsIGlzdCBlaW4gTXl0aG9zLiJ9LHsiaWQiOjgwNSwiY2F0IjoidW1mcmFnZSIsInEiOiJXb3JhbiBkYWNo
dGVuIGp1bmdlIE3DpG5uZXIgaW4gZWluZXIgS2xpY2stWsOkaGxlci1TdHVkaWUgKDIwMTEpIGZhc3QgZ2VuYXVzbyBvZnQgd2ll
IGFuIFNleD8iLCJhIjpbIkFuIEVzc2VuIiwiQW4gRnXDn2JhbGwiLCJBbiBkaWUgQXJiZWl0IiwiQW4gaWhyZSBNdXR0ZXIiXSwi
ZmFjdCI6IlJ1bmQgMTgtbWFsIGFtIFRhZyBkYWNodGVuIHNpZSBhbnMgRXNzZW4g4oCTIGZhc3Qgc28gb2Z0IHdpZSBhbiBTZXgg
KHJ1bmQgMTktbWFsKS4gQW4gU2NobGFmIGRhY2h0ZW4gc2llIGV0d2EgMTEtbWFsLiJ9LHsiaWQiOjgwNiwiY2F0IjoidW1mcmFn
ZSIsInEiOiJXaWUgbGVybmVuIHNpY2ggUGFhcmUgaW4gZGVuIFVTQSBsYXV0IGVpbmVyIGdyb8OfZW4gU3R1ZGllICgyMDE5KSBo
ZXV0ZSBhbSBow6R1Zmlnc3RlbiBrZW5uZW4/IiwiYSI6WyJPbmxpbmUiLCLDnGJlciBGcmV1bmRlIiwiQmVpIGRlciBBcmJlaXQi
LCJCZXRydW5rZW4gaW4gZGVyIEJhciJdLCJmYWN0IjoiMjAxNyBoYXR0ZW4gc2ljaCBydW5kIDM5IFByb3plbnQgZGVyIGhldGVy
b3NleHVlbGxlbiBQYWFyZSBvbmxpbmUga2VubmVuZ2VsZXJudCDigJMgMjAwOSB3YXJlbiBlcyBlcnN0IDIyIFByb3plbnQuIEZy
w7xoZXIgbGllZiBlcyBhbSBow6R1Zmlnc3RlbiDDvGJlciBGcmV1bmRlLiJ9LHsiaWQiOjgwNywiY2F0IjoidW1mcmFnZSIsInEi
OiJXaWUgdmllbGUgT25saW5lLURhdGVyIHNjaHVtbWVsdGVuIGxhdXQgZWluZXIgU3R1ZGllICgyMDA4KSBiZWkgR3LDtsOfZSwg
R2V3aWNodCBvZGVyIEFsdGVyPyIsImEiOlsiUnVuZCA4MCAlIiwiUnVuZCAxMCAlIiwiUnVuZCA0MCAlIiwiS2VpbmVyIOKAkyBh
bGxlIGVocmxpY2giXSwiZmFjdCI6Ik1laXN0IG51ciBlaW4gYmlzc2NoZW46IE3DpG5uZXIgbWFjaHRlbiBzaWNoIGVoZXIgZ3LD
tsOfZXIsIEZyYXVlbiBlaGVyIGxlaWNodGVyLiBOYWNoZ2VtZXNzZW4gd3VyZGUgbWl0IE1hw59iYW5kIHVuZCBXYWFnZS4ifSx7
ImlkIjo4MDgsImNhdCI6InVtZnJhZ2UiLCJxIjoiV2llIG9mdCBsw7xnZW4gTWVuc2NoZW4gbGF1dCBlaW5lciBiZWthbm50ZW4g
VGFnZWJ1Y2gtU3R1ZGllICgxOTk2KSBpbSBTY2huaXR0IHBybyBUYWc/IiwiYSI6WyJFdHdhIDEtIGJpcyAyLW1hbCIsIk5pZSDi
gJMgc2FnZW4gamVkZW5mYWxscyBhbGxlIiwiRXR3YSAyMC1tYWwiLCJFdHdhIDIwMC1tYWwiXSwiZmFjdCI6IlN0dWRpZXJlbmRl
IGthbWVuIGF1ZiBydW5kIHp3ZWkgTMO8Z2VuIHBybyBUYWcsIGFuZGVyZSBFcndhY2hzZW5lIGF1ZiBldHdhIGVpbmUg4oCTIG1l
aXN0IGtsZWluZSBOb3Rsw7xnZW4uIn0seyJpZCI6ODA5LCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBkZXV0c2NoZSBB
bmdlc3RlbGx0ZSBoYWJlbiBsYXV0IFlvdUdvdiAoMjAxNSkgc2Nob24gbWFsIGV0d2FzIGF1cyBkZW0gQsO8cm8gbWl0IG5hY2gg
SGF1c2UgZ2Vub21tZW4/IiwiYSI6WyJSdW5kIDQgdm9uIDEwIiwiUnVuZCAxIHZvbiAxMCIsIlJ1bmQgOSB2b24gMTAiLCJLZWlu
ZXIg4oCTIGVocmxpY2ghIl0sImZhY3QiOiJBbSBow6R1Zmlnc3RlbiB3YXJlbiBlcyBCw7xyb21hdGVyaWFsaWVuIHdpZSBLdWxp
cyB1bmQgQmzDtmNrZSAoMjMgJSkuIFVuZCBqZWRlciBad2VpdGUgbnV0enRlIELDvHJvZ2Vyw6R0ZSB3aWUgZGVuIERydWNrZXIg
YXVjaCBwcml2YXQuIn0seyJpZCI6ODEwLCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBBcmJlaXRuZWhtZXIgaW4gRGV1
dHNjaGxhbmQgdGVsZWZvbmllcmVuIGxhdXQgWW91R292ICgyMDE2KSB3w6RocmVuZCBkZXIgQXJiZWl0c3plaXQgcHJpdmF0PyIs
ImEiOlsiUnVuZCBkcmVpIFZpZXJ0ZWwiLCJSdW5kIGVpbiBaZWhudGVsIiwiUnVuZCBlaW4gRHJpdHRlbCIsIktlaW5lciDigJMg
bnVyIGRlciBDaGVmIl0sImZhY3QiOiJGcmF1ZW4gKDgyICUpIGjDpHVmaWdlciBhbHMgTcOkbm5lciAoNjkgJSkg4oCTIHVuZCBi
ZWkgZGVuIMO8YmVyIDU1LUrDpGhyaWdlbiBzb2dhciA4NSBQcm96ZW50LiJ9LHsiaWQiOjgxMSwiY2F0IjoidW1mcmFnZSIsInEi
OiJXaWUgdmllbGUgTWVuc2NoZW4gdmVybGllw59lbiBpbiBlaW5lciBCZW9iYWNodHVuZ3NzdHVkaWUgKDIwMjMpIMO2ZmZlbnRs
aWNoZSBUb2lsZXR0ZW4sIG9obmUgc2ljaCBkaWUgSMOkbmRlIHp1IHdhc2NoZW4/IiwiYSI6WyJSdW5kIGplZGVyIFplaG50ZSIs
IlJ1bmQgamVkZXIgSHVuZGVydHN0ZSIsIlJ1bmQgamVkZXIgWndlaXRlIiwiS2VpbmVyIl0sImZhY3QiOiJSaWNodGlnIGdyw7xu
ZGxpY2ggd3VzY2hlbiBzaWNoIG51ciA2IFByb3plbnQgZGVyIE3DpG5uZXIgdW5kIDE1IFByb3plbnQgZGVyIEZyYXVlbi4gQmVv
YmFjaHRldCB3dXJkZW4gcnVuZCAxLjAwMCBNZW5zY2hlbi4ifSx7ImlkIjo4MTIsImNhdCI6InVtZnJhZ2UiLCJxIjoiV2llIHZp
ZWxlIERldXRzY2hlIGhhYmVuIHNpY2ggbGF1dCBZb3VHb3YgKDIwMjQpIHNjaG9uIG1hbCBrcmFua2dlbWVsZGV0LCBvaG5lIGty
YW5rIHp1IHNlaW4/IiwiYSI6WyJSdW5kIDMgdm9uIDEwIiwiUnVuZCAxIHZvbiAxMDAiLCJSdW5kIDEgdm9uIDEwIiwiQWxsZSBh
dcOfZXIgZGVtIENoZWYiXSwiZmFjdCI6IjI5IFByb3plbnQgZ2FiZW4gZXMgaW4gZGVyIFVtZnJhZ2UgenUg4oCTIGFsc28gZmFz
dCBqZWRlciBEcml0dGUuIn0seyJpZCI6ODEzLCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBNZW5zY2hlbiBtw7xzc2Vu
IGxhdXQgZWluZXIgU3R1ZGllIG5hY2ggS2FmZmVlIGF1ZnMgS2xvIChkYXMgZ3Jvw59lIEdlc2Now6RmdCk/IiwiYSI6WyJSdW5k
IDMgdm9uIDEwIiwiRmFzdCBhbGxlIiwiUnVuZCAxIHZvbiAxMDAiLCJOdXIgTcOkbm5lciJdLCJmYWN0IjoiSW4gZGVyIFN0dWRp
ZSAoMTk5MCkgcmVndGUgS2FmZmVlIGJlaSBpaG5lbiBkZW4gRGFybSBzY2hvbiBuYWNoIHdlbmlnZW4gTWludXRlbiBhbiDigJMg
ZW50a29mZmVpbmllcnRlciDDvGJyaWdlbnMgZmFzdCBnZW5hdXNvLiBFcyBsaWVndCBhbHNvIG5pY2h0IG51ciBhbSBLb2ZmZWlu
LiJ9LHsiaWQiOjgxNCwiY2F0IjoidW1mcmFnZSIsInEiOiJXaWUgdmllbGUgVVMtRXJ3YWNoc2VuZSBnYWJlbiBpbiBVbWZyYWdl
biB6dSwgc2Nob24gbWFsIGlucyBTY2h3aW1tYmVja2VuIGdlcGlua2VsdCB6dSBoYWJlbj8iLCJhIjpbIlJ1bmQgamVkZXIgRsO8
bmZ0ZSIsIlJ1bmQgamVkZXIgSHVuZGVydHN0ZSIsIkZhc3QgYWxsZSIsIktlaW5lciDigJMgZGFzIFdhc3NlciBmw6RyYnQgc2lj
aCBqYSJdLCJmYWN0IjoiU28gZGFzIEVyZ2VibmlzIHZvbiBVbWZyYWdlbiBkZXMgV2F0ZXIgUXVhbGl0eSAmIEhlYWx0aCBDb3Vu
Y2lsLiBFaW4gRmFyYnN0b2ZmLCBkZXIgUGlwaSBpbSBXYXNzZXIgdmVycsOkdCwgaXN0IMO8YnJpZ2VucyBlaW4gTXl0aG9zLiJ9
LHsiaWQiOjgxNSwiY2F0IjoidW1mcmFnZSIsInEiOiJXaWUgdmllbGUgUGF0aWVudGVuIGhhYmVuIGlocmVtIEFyenQgbGF1dCBl
aW5lciBVUy1TdHVkaWUgKDIwMTgpIHNjaG9uIG1hbCBldHdhcyB2ZXJzY2h3aWVnZW4gb2RlciBnZWZsdW5rZXJ0PyIsImEiOlsi
NjAgYmlzIDgwICUiLCJSdW5kIDUgJSIsIlJ1bmQgMjAgJSIsIktlaW5lciDigJMgYmVpbSBBcnp0IGzDvGd0IG1hbiBuaWNodCJd
LCJmYWN0IjoiSW4gendlaSBPbmxpbmUtVW1mcmFnZW4gd2FyZW4gZXMgODEgdW5kIDYxIFByb3plbnQuIEFtIGjDpHVmaWdzdGVu
IHZlcnNjaHdpZWdlbiBzaWUsIGRhc3Mgc2llIG1pdCBlaW5lbSBSYXQgbmljaHQgZWludmVyc3RhbmRlbiB3YXJlbiBvZGVyIGlo
biBuaWNodCB2ZXJzdGFuZGVuIGhhdHRlbi4ifSx7ImlkIjo4MTYsImNhdCI6InVtZnJhZ2UiLCJxIjoiV2llIHZpZWxlIEVyd2Fj
aHNlbmUgaGFiZW4gbGF1dCBlaW5lciBub3J3ZWdpc2NoZW4gU3R1ZGllICgyMDEwKSBzY2hvbiBtYWwgaW0gU2NobGFmIGdlc3By
b2NoZW4/IiwiYSI6WyJSdW5kIHp3ZWkgRHJpdHRlbCIsIlJ1bmQgNSAlIiwiUnVuZCBlaW4gRHJpdHRlbCIsIk51ciBMZXV0ZSBt
aXQgR2VoZWltbmlzc2VuIl0sImZhY3QiOiJSdW5kIDY3IFByb3plbnQg4oCTIGluIGRlbiBsZXR6dGVuIGRyZWkgTW9uYXRlbiBp
bW1lcmhpbiBub2NoIGZhc3QgamVkZXIgRsO8bmZ0ZS4gU2NobGFmZ2V3YW5kZWx0IHdhcmVuIHJ1bmQgMjIgUHJvemVudCBzY2hv
biBtYWwuIn0seyJpZCI6ODE3LCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBCZXJ1ZnN0w6R0aWdlIGRyw7xja2VuIGxh
dXQgZWluZXIgVVMtU3R1ZGllICgyMDIyKSByZWdlbG3DpMOfaWcgZGllIFNjaGx1bW1lcnRhc3RlPyIsImEiOlsiTWVociBhbHMg
ZGllIEjDpGxmdGUiLCJSdW5kIGplZGVyIFp3YW56aWdzdGUiLCJSdW5kIGplZGVyIFZpZXJ0ZSIsIk51ciBMZXV0ZSBtaXQgS2F0
ZXIiXSwiZmFjdCI6IjU3IFByb3plbnQgZGVyIDQ1MCBCZWZyYWd0ZW4gd2FyZW4gR2V3b2huaGVpdHMtU25vb3plciwgRnJhdWVu
IGjDpHVmaWdlciBhbHMgTcOkbm5lci4gRGllIEZvcnNjaGVyIHNlaGVuIGRhcyBTbm9vemVuIGVoZXIgYWxzIFplaWNoZW4gdm9u
IE3DvGRpZ2tlaXQuIn0seyJpZCI6ODE4LCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBGcmF1ZW4gc2V0emVuIHNpY2gg
bGF1dCBlaW5lciBicml0aXNjaGVuIFN0dWRpZSAoMTk5MSkgYXVmIMO2ZmZlbnRsaWNoZW4gVG9pbGV0dGVuIG5pY2h0IGhpbiwg
c29uZGVybiBzY2h3ZWJlbj8iLCJhIjpbIlJ1bmQgODUgJSIsIlJ1bmQgMTUgJSIsIlJ1bmQgNTAgJSIsIktlaW5lIOKAkyB6dSBh
bnN0cmVuZ2VuZCJdLCJmYWN0IjoiTnVyIDIgUHJvemVudCBzZXR6dGVuIHNpY2ggZGlyZWt0LCAxMiBQcm96ZW50IGxlZ3RlbiBQ
YXBpZXIgYXVzLiBCZWltIFNjaHdlYmVuIGZsb3NzIGRlciBVcmluIGltIFRlc3QgcnVuZCBlaW4gRsO8bmZ0ZWwgbGFuZ3NhbWVy
LCB1bmQgbWVociBibGllYiBpbiBkZXIgQmxhc2UuIn0seyJpZCI6ODE5LCJjYXQiOiJ1bWZyYWdlIiwicSI6IldpZSB2aWVsZSBF
cndhY2hzZW5lIGluIERldXRzY2hsYW5kIG5laG1lbiBsYXV0IFlvdUdvdiAoMjAyNSkgZGFzIEhhbmR5IG1pdCBhdWZzIEtsbz8i
LCJhIjpbIkd1dCBkaWUgSMOkbGZ0ZSIsIlJ1bmQgamVkZXIgWmVobnRlIiwiRmFzdCBhbGxlIiwiS2VpbmVyIOKAkyB6dSBla2xp
ZyJdLCJmYWN0IjoiRXMgd2FyZW4gNTQgUHJvemVudCDigJMgTcOkbm5lciAoNTggJSkgaMOkdWZpZ2VyIGFscyBGcmF1ZW4gKDQ5
ICUpLiBCZWkgSsO8bmdlcmVuIHNpbmQgZXMgbm9jaCBkZXV0bGljaCBtZWhyLiJ9LHsiaWQiOjgyMCwiY2F0IjoidW1mcmFnZSIs
InEiOiJXaWUgdmllbGUgVVMtQW1lcmlrYW5lciBzY2hsYWZlbiBsYXV0IGVpbmVyIFVtZnJhZ2UgKDIwMjMpIG1hbmNobWFsIGdl
dHJlbm50IHZvbSBQYXJ0bmVyLCB1bSBiZXNzZXIgenUgc2NobGFmZW4/IiwiYSI6WyJNZWhyIGFscyBlaW4gRHJpdHRlbCIsIlJ1
bmQgMyAlIiwiUnVuZCAxMCAlIiwiQWxsZSwgZGllIHNjaG5hcmNoZW4iXSwiZmFjdCI6Ik3DpG5uZXIgem9nZW4gZGFmw7xyIGRl
dXRsaWNoIGjDpHVmaWdlciBhdXMgZGVtIFNjaGxhZnppbW1lciBhdXMgYWxzIEZyYXVlbiAoNDUgenUgMjUgUHJvemVudCkuIEZh
Y2hsZXV0ZSBzcHJlY2hlbiB2b24gZGVyIOKAnlNjaGxhZi1TY2hlaWR1bmfigJwuIn0seyJpZCI6NDA1LCJjYXQiOiJlc3NlbiIs
InEiOiJXYXMgd2FyIGluIGRlbiBBbmZhbmdzamFocmVuIGluIENvY2EtQ29sYSBlbnRoYWx0ZW4/IiwiYSI6WyJLb2thaW4iLCJB
bGtvaG9sIiwiT3BpdW0iLCJBYnNpbnRoIl0sImZhY3QiOiJCaXMgZXR3YSAxOTAzIHN0ZWNrdGUgZXR3YXMgS29rYWluIGF1cyBL
b2thLUJsw6R0dGVybiBkcmluLiBIZXV0ZSB3ZXJkZW4gZW50a29rYWluaXNpZXJ0ZSBCbMOkdHRlciBhbHMgQXJvbWEgdmVyd2Vu
ZGV0LiJ9LHsiaWQiOjQwNywiY2F0IjoiZXNzZW4iLCJxIjoiV29mw7xyIHN0ZWh0IGRlciBOYW1lIEhBUklCTz8iLCJhIjpbIkhh
bnMgUmllZ2VsIEJvbm4iLCJIYXJ0ZSBSaWVnZWwgQm9uYm9ucyIsIkhhbWJ1cmdlciBSaWVzZW4tQm9uYm9ucyIsIkhhcnplciBS
w7xiZW5ib25ib25zIl0sImZhY3QiOiJIYW5zIFJpZWdlbCBncsO8bmRldGUgZGllIEZpcm1hIDE5MjAgaW4gQm9ubi4gMTkyMiBl
cmZhbmQgZXIgZGVuIOKAnlRhbnpiw6RyZW7igJwg4oCTIGRlbiBWb3Jsw6R1ZmVyIGRlciBHb2xkYsOkcmVuLiJ9LHsiaWQiOjQx
MywiY2F0IjoiZXNzZW4iLCJxIjoiV2FzIGhpbGZ0IGFtIGJlc3RlbiBnZWdlbiBkYXMgQnJlbm5lbiBuYWNoIHNjaGFyZmVtIENo
aWxpPyIsImEiOlsiTWlsY2giLCJXYXNzZXIiLCJCaWVyIiwiTm9jaCBtZWhyIENoaWxpIl0sImZhY3QiOiJEYXMgc2NoYXJmZSBD
YXBzYWljaW4gbMO2c3Qgc2ljaCBpbiBGZXR0IHVuZCB3aXJkIHZvbSBNaWxjaGVpd2Vpw58gQ2FzZWluIGdlYnVuZGVuLiBXYXNz
ZXIgdmVydGVpbHQgZGllIFNjaMOkcmZlIGVoZXIgbnVyLiJ9LHsiaWQiOjQxOCwiY2F0IjoiZXNzZW4iLCJxIjoiQmlzIHdhbm4g
c29sbCBtYW4gZWluZSBXZWnDn3d1cnN0IHRyYWRpdGlvbmVsbCBnZWdlc3NlbiBoYWJlbj8iLCJhIjpbIkJpcyAxMiBVaHIgbWl0
dGFncyIsIkJpcyBTb25uZW5hdWZnYW5nIiwiQmlzIDE4IFVociIsIkJpcyB6dW0gZXJzdGVuIFdlacOfYmllciJdLCJmYWN0Ijoi
RnLDvGhlciBnYWIgZXMga2VpbmUgS8O8aGx1bmcuIERpZSBtb3JnZW5zIGZyaXNjaCBnZW1hY2h0ZW4gV8O8cnN0ZSBzb2xsdGVu
IOKAnmRhcyBad8O2bGZ1aHJsw6R1dGVuIG5pY2h0IGjDtnJlbuKAnCwgZGFtaXQgc2llIG5pY2h0IHZlcmRlcmJlbi4ifSx7Imlk
Ijo0MjIsImNhdCI6ImVzc2VuIiwicSI6IldhcyBpc3QgZGFzIEJlc29uZGVyZSBhbSBLYWZmZWUg4oCeS29waSBMdXdha+KAnD8i
LCJhIjpbIkRpZSBCb2huZW4ga2FtZW4gYXVzIGVpbmVtIFRpZXItSGludGVybiIsIkVyIHfDpGNoc3QgbnVyIGFuIEjDpG5nZW4g
dm9uIFZ1bGthbmVuIiwiRXIgd2lyZCBudXIgYmVpIFZvbGxtb25kIHZvbiBIYW5kIGdlcGZsw7xja3QiLCJFciByZWlmdCBkcmVp
IEphaHJlIGluIEjDtmhsZW4iXSwiZmFjdCI6IlNjaGxlaWNoa2F0emVuIGZyZXNzZW4gZGllIEthZmZlZWtpcnNjaGVuIHVuZCBz
Y2hlaWRlbiBkaWUgQm9obmVuIHdpZWRlciBhdXMuIERlciBLYWZmZWUgZ2Vow7ZydCB6dSBkZW4gdGV1ZXJzdGVuIGRlciBXZWx0
IOKAkyBUaWVyc2Now7x0emVyIGtyaXRpc2llcmVuLCBkYXNzIHZpZWxlIFRpZXJlIGRhZsO8ciBpbiBLw6RmaWdlbiBsZWJlbi4i
fSx7ImlkIjo0MjUsImNhdCI6ImVzc2VuIiwicSI6IldhcyBpc3QgZGFzIEJlc29uZGVyZSBhbSBzYXJkaXNjaGVuIEvDpHNlIOKA
nkNhc3UgTWFyenXigJw/IiwiYSI6WyJFciBlbnRow6RsdCBsZWJlbmRlIE1hZGVuIiwiRXIgaXN0IGJsYXUgZ2Vmw6RyYnQiLCJF
ciByZWlmdCBpbSBNZWVyIiwiRXIgaXN0IGF1cyBFc2Vsc21pbGNoIl0sImZhY3QiOiJMYXJ2ZW4gZGVyIEvDpHNlZmxpZWdlIHpl
cnNldHplbiBkYXMgRmV0dCwgdW5kIGRlciBLw6RzZSB3aXJkIHdlaWNoLiBXZWlsIGVyIGdlZ2VuIEh5Z2llbmV2b3JzY2hyaWZ0
ZW4gdmVyc3TDtsOfdCwgZGFyZiBlciBlaWdlbnRsaWNoIG5pY2h0IHZlcmthdWZ0IHdlcmRlbi4ifSx7ImlkIjo0MjcsImNhdCI6
ImVzc2VuIiwicSI6IldhcyBpc3QgYW4gQmFuYW5lbiBsZWljaHQgcmFkaW9ha3Rpdj8iLCJhIjpbIkRhcyBuYXTDvHJsaWNoZSBL
YWxpdW0iLCJEaWUgU2NoYWxlIGR1cmNoIFNvbm5lbmxpY2h0IiwiRWluIFBmbGFuemVuc2NodXR6bWl0dGVsIiwiTmljaHRzIOKA
kyBkYXMgaXN0IGVpbiBNeXRob3MiXSwiZmFjdCI6IkVpbiB3aW56aWdlciBUZWlsIGRlcyBLYWxpdW1zIGlzdCByYWRpb2FrdGl2
ZXMgS2FsaXVtLTQwLiBHZWbDpGhybGljaCBpc3QgZGFzIG5pY2h0IOKAkyB1bnNlciBLw7ZycGVyIGVudGjDpGx0IHNlbGJzdCBz
dMOkbmRpZyBLYWxpdW0tNDAuIn0seyJpZCI6NDMyLCJjYXQiOiJlc3NlbiIsInEiOiJXYXMgaXN0IOKAnkFyYWNoaWJ1dHlyb3Bo
b2JpZeKAnD8iLCJhIjpbIkFuZ3N0LCBkYXNzIEVyZG51c3NidXR0ZXIgYW0gR2F1bWVuIGtsZWJ0IiwiQW5nc3Qgdm9yIFNwaW5u
ZW4gaW0gRXNzZW4iLCJBbmdzdCB2b3IgQnV0dGVyIiwiQW5nc3Qgdm9yIGRlbSBLb2NoZW4iXSwiZmFjdCI6IkRhcyBXb3J0IGlz
dCBlaGVyIGVpbiBTY2hlcnogYWxzIGVpbmUgZWNodGUgRGlhZ25vc2Ug4oCTIHplaWd0IGFiZXIsIGRhc3MgZXMgZsO8ciBmYXN0
IGplZGUgQW5nc3QgZWluZW4gRmFjaGJlZ3JpZmYgZ2lidC4ifSx7ImlkIjo0MzQsImNhdCI6ImVzc2VuIiwicSI6IldhcyBrYW5u
IHBhc3NpZXJlbiwgd2VubiBtYW4gc2VociB2aWVsIE11c2thdG51c3MgaXNzdD8iLCJhIjpbIkhhbGx1emluYXRpb25lbiIsIkRp
ZSBaw6RobmUgd2VyZGVuIGdyw7xuIiwiRGllIEhhdXQgcmllY2h0IHRhZ2VsYW5nIG5hY2ggV2VpaG5hY2h0ZW4iLCJHYXIgbmlj
aHRzIl0sImZhY3QiOiJJbiBncsO2w59lcmVuIE1lbmdlbiDigJMgZXR3YSBhYiBlaW5lciBnYW56ZW4gZ2VyaWViZW5lbiBOdXNz
IOKAkyBrYW5uIHNpZSDDnGJlbGtlaXQsIEhlcnpyYXNlbiB1bmQgSGFsbHV6aW5hdGlvbmVuIGF1c2zDtnNlbi4gWnVtIFfDvHJ6
ZW4gcmVpY2h0IGVpbmUgUHJpc2UuIn0seyJpZCI6NDM1LCJjYXQiOiJlc3NlbiIsInEiOiJHZWjDtnJ0IGluIGVpbmUga2xhc3Np
c2NoZSByw7ZtaXNjaGUgQ2FyYm9uYXJhIFNhaG5lPyIsImEiOlsiTmVpbiIsIkphLCB2aWVsIiwiSmEsIGVpbiBTY2h1c3MiLCJO
dXIgaW4gRGV1dHNjaGxhbmQiXSwiZmFjdCI6IktsYXNzaXNjaCBzaW5kIEVpZ2VsYiwgR3VhbmNpYWxlIChTY2h3ZWluZWJhY2tl
KSwgUGVjb3Jpbm8gdW5kIHNjaHdhcnplciBQZmVmZmVyLiBDcmVtaWcgd2lyZCBzaWUgZHVyY2ggZGFzIEVpLiJ9LHsiaWQiOjQ0
MCwiY2F0IjoiZXNzZW4iLCJxIjoiV2FzIHplaWd0ZSBlaW5lIFN0dWRpZSAoMjAxNikgenVyIOKAnjUtU2VrdW5kZW4tUmVnZWzi
gJwgZsO8ciBydW50ZXJnZWZhbGxlbmVzIEVzc2VuPyIsImEiOlsiS2VpbWUgc3ByaW5nZW4gc29mb3J0IMO8YmVyIiwiRGllIFJl
Z2VsIHN0aW1tdCBnZW5hdSIsIkVyc3QgbmFjaCAzMCBTZWt1bmRlbiB3aXJkIGVzIGVrbGlnIiwiQXVmIFRlcHBpY2ggaXN0IGVz
IGFtIHNjaGxpbW1zdGVuIl0sImZhY3QiOiJBbSBtZWlzdGVuIEtlaW1lIG5haG0gbmFzc2UgV2Fzc2VybWVsb25lIGF1ZiwgYW0g
d2VuaWdzdGVuIEd1bW1pYsOkcmNoZW4uIEF1ZiBUZXBwaWNoIGdpbmdlbiBzb2dhciB3ZW5pZ2VyIEtlaW1lIMO8YmVyIGFscyBh
dWYgRmxpZXNlbiBvZGVyIEVkZWxzdGFobC4ifSx7ImlkIjo1MDEsImNhdCI6Imt1cmlvcyIsInEiOiJXaWUgbGFuZ2UgaGF0dGUg
ZGVyIEFtZXJpa2FuZXIgQ2hhcmxlcyBPc2Jvcm5lIHVudW50ZXJicm9jaGVuIFNjaGx1Y2thdWY/IiwiYSI6WyI2OCBKYWhyZSIs
IjY4IFRhZ2UiLCI2IE1vbmF0ZSIsIjggSmFocmUiXSwiZmFjdCI6IlZvbiAxOTIyIGJpcyAxOTkwIOKAkyBnZXNjaMOkdHp0IHJ1
bmQgNDMwIE1pbGxpb25lbiBIaWNrc2VyLiBUcm90emRlbSBoZWlyYXRldGUgZXIgendlaW1hbCB1bmQgYmVrYW0gYWNodCBLaW5k
ZXIuIn0seyJpZCI6NTE0LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2llIHZpZWwgR2VsZCBib3QgQmllbGVmZWxkIDIwMTkgZsO8ciBk
ZW4gQmV3ZWlzLCBkYXNzIGVzIGRpZSBTdGFkdCBuaWNodCBnaWJ0PyIsImEiOlsiMSBNaWxsaW9uIEV1cm8iLCIxLjAwMCBFdXJv
IiwiMTAwIEV1cm8iLCJFaW5lbiBLYXN0ZW4gQmllciJdLCJmYWN0IjoiRGllIOKAnkJpZWxlZmVsZC1WZXJzY2h3w7ZydW5n4oCc
IGlzdCBlaW4gSW50ZXJuZXQtV2l0eiB2b24gMTk5NC4gRGVuIEJld2VpcyBrb25udGUgbmF0w7xybGljaCBuaWVtYW5kIGxpZWZl
cm4uIn0seyJpZCI6NTE2LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2FzIHplaWd0ZSBkaWUgZXJzdGUgV2ViY2FtIGRlciBXZWx0ICgx
OTkxLCBVbmkgQ2FtYnJpZGdlKT8iLCJhIjpbIkVpbmUgS2FmZmVlbWFzY2hpbmUiLCJFaW4gQXF1YXJpdW0iLCJFaW5lbiBQYXJr
cGxhdHoiLCJEaWUgU2NobGFuZ2Ugdm9yIGRlciBCw7xyby1Ub2lsZXR0ZSJdLCJmYWN0IjoiRGllIEZvcnNjaGVyIHdvbGx0ZW4g
c2VoZW4sIG9iIG5vY2ggS2FmZmVlIGRhIGlzdCwgYmV2b3Igc2llIGRlbiBXZWcgenVyIEthbm5lIG1hY2h0ZW4uIEFiIDE5OTMg
d2FyIGRhcyBCaWxkIGltIEludGVybmV0IHp1IHNlaGVuLiJ9LHsiaWQiOjUxOSwiY2F0Ijoia3VyaW9zIiwicSI6IldhcyBpc3Qg
ZGFzIEdyw7bDn3RlLCBkYXMgZGVyIEZyYW56b3NlIE1pY2hlbCBMb3RpdG8gKOKAnk1vbnNpZXVyIE1hbmdldG91dOKAnCkgYXVm
Z2VnZXNzZW4gaGF0PyIsImEiOlsiRWluIEZsdWd6ZXVnIiwiRWluIEZhaHJyYWQiLCJFaW4gRmVybnNlaGVyIiwiRWluIEVpbmth
dWZzd2FnZW4iXSwiZmFjdCI6IkVyIHplcmxlZ3RlIGVpbmUgQ2Vzc25hIDE1MCB1bmQgYcOfIHNpZSB2b24gMTk3OCBiaXMgMTk4
MCBTdMO8Y2sgZsO8ciBTdMO8Y2sgYXVmLiBGYWhycsOkZGVyLCBFaW5rYXVmc3dhZ2VuIHVuZCBGZXJuc2VoZXIgc3RhbmRlbiBh
dWNoIGF1ZiBzZWluZW0gU3BlaXNlcGxhbi4ifSx7ImlkIjo1MjEsImNhdCI6Imt1cmlvcyIsInEiOiJXYXJ1bSBiZW5hbm50ZSBz
aWNoIGRhcyDDtnN0ZXJyZWljaGlzY2hlIERvcmYgRnVja2luZyAyMDIxIHVtPyIsImEiOlsiV2VnZW4gc3TDpG5kaWcgZ2VrbGF1
dGVyIE9ydHNzY2hpbGRlciIsIldlZ2VuIGVpbmVyIHZlcmxvcmVuZW4gV2V0dGUiLCJXZWdlbiBlaW5lcyBGaWxtcyIsIldlZ2Vu
IGVpbmVyIEdlbWVpbmRlZnVzaW9uIl0sImZhY3QiOiJUb3VyaXN0ZW4gZm90b2dyYWZpZXJ0ZW4gc2ljaCB2b3IgZGVuIFNjaGls
ZGVybiB1bmQgbmFobWVuIHNpZSBvZnQgbWl0LiBTZWl0IDIwMjEgaGVpw590IGRlciBPcnQgRnVnZ2luZy4ifSx7ImlkIjo1Mjgs
ImNhdCI6Imt1cmlvcyIsInEiOiJXZWxjaGUgQmVoYW5kbHVuZyBnZWdlbiBEYXVlci1TY2hsdWNrYXVmIGJyYWNodGUgMjAwNiBk
ZW4gSWctTm9iZWxwcmVpcyBmw7xyIE1lZGl6aW4/IiwiYSI6WyJFaW5lIE1hc3NhZ2UgaW0gRW5kZGFybSIsIkVpbiBLb3Bmc3Rh
bmQgbWl0IFppdHJvbmUiLCJFaW4gZ3Jvw59lciBTY2hyZWNrIiwiRWluIEzDtmZmZWwgU2VuZiJdLCJmYWN0Ijoiw4RyenRlIGhh
dHRlbiBiZXJpY2h0ZXQsIGRhc3MgZWluZSBGaW5nZXJtYXNzYWdlIGltIFBvIFBhdGllbnRlbiB2b20gaGFydG7DpGNraWdlbiBT
Y2hsdWNrYXVmIGJlZnJlaXRlLiBEZXIgSWctTm9iZWxwcmVpcyBlaHJ0IEZvcnNjaHVuZywgZGllIGVyc3QgenVtIExhY2hlbiB1
bmQgZGFubiB6dW0gTmFjaGRlbmtlbiBicmluZ3QuIn0seyJpZCI6NTI5LCJjYXQiOiJrdXJpb3MiLCJxIjoiV28gdHV0IGVpbiBC
aWVuZW5zdGljaCBsYXV0IGVpbmVtIFNlbGJzdHZlcnN1Y2ggKElnLU5vYmVscHJlaXMgMjAxNSkgYW0gbWVpc3RlbiB3ZWg/Iiwi
YSI6WyJJbSBOYXNlbmxvY2giLCJBbSBQZW5pcyIsIkFuIGRlciBGdcOfc29obGUiLCJBdWYgZGVyIEtvcGZoYXV0Il0sImZhY3Qi
OiJEZXIgRm9yc2NoZXIgbGllw58gc2ljaCBhbiAyNSBLw7ZycGVyc3RlbGxlbiBzdGVjaGVuLiBQbGF0eiAxOiBOYXNlbmxvY2gs
IFBsYXR6IDI6IE9iZXJsaXBwZSwgUGxhdHogMzogUGVuaXMuIEFtIHdlbmlnc3RlbiB3ZWggdGF0IGVzIGFtIFNjaMOkZGVsLiJ9
LHsiaWQiOjUzMCwiY2F0Ijoia3VyaW9zIiwicSI6IldlbGNoZXIgUGluZ3VpbiB3dXJkZSB2b24gZGVyIG5vcndlZ2lzY2hlbiBL
w7ZuaWdzZ2FyZGUgenVtIFJpdHRlciBnZXNjaGxhZ2VuPyIsImEiOlsiU2lyIE5pbHMgT2xhdiIsIlNpciBQaW5ndSIsIlNpciBU
dXgiLCJTaXIgSGFwcHkgRmVldCJdLCJmYWN0IjoiRGVyIEvDtm5pZ3NwaW5ndWluIGxlYnQgaW0gWm9vIHZvbiBFZGluYnVyZ2gg
dW5kIGlzdCBNYXNrb3R0Y2hlbiBkZXIgR2FyZGUuIFJpdHRlciBpc3QgZXIgc2VpdCAyMDA4IOKAkyB1bmQgc2VpdCAyMDIzIHNv
Z2FyIEdlbmVyYWxtYWpvci4ifSx7ImlkIjo1MzQsImNhdCI6Imt1cmlvcyIsInEiOiJXaWUgbGFuZ2UgbGVidGUgZGFzIEh1aG4g
4oCeTWlrZeKAnCBpbiBkZW4gVVNBIG9obmUgS29wZj8iLCJhIjpbIkV0d2EgMTggTW9uYXRlIiwiRXR3YSAxOCBNaW51dGVuIiwi
RXR3YSAxOCBTdHVuZGVuIiwiRXR3YSAxOCBUYWdlIl0sImZhY3QiOiJCZWltIFNjaGxhY2h0ZW4gMTk0NSBibGllYiBlaW4gVGVp
bCBkZXMgSGlybnN0YW1tcyBlcmhhbHRlbi4gTWlrZSB3dXJkZSBtaXQgZWluZXIgUGlwZXR0ZSBnZWbDvHR0ZXJ0IHVuZCBhbHMg
QXR0cmFrdGlvbiBkdXJjaHMgTGFuZCBnZWZhaHJlbi4ifSx7ImlkIjo1MzUsImNhdCI6Imt1cmlvcyIsInEiOiJXYXMgaXN0IGRh
cyDigJ5QaGFudG9tdmlicmF0aW9ucy1TeW5kcm9t4oCcPyIsImEiOlsiRWluZ2ViaWxkZXRlcyBIYW5keS1WaWJyaWVyZW4iLCJF
aW4ga2FwdXR0ZXIgVmlicmF0aW9uc21vdG9yIGltIEhhbmR5IiwiWml0dGVybiBuYWNoIHp1IHZpZWwgS2FmZmVlIiwiRWluIFBm
ZWlmdG9uIGltIE9ociJdLCJmYWN0IjoiSW4gVW1mcmFnZW4gZ2lidCBlaW4gZ3Jvw59lciBUZWlsIGRlciBIYW5keW51dHplciBh
biwgZGFzIHNjaG9uIGVybGVidCB6dSBoYWJlbi4gRGFzIEdlaGlybiBkZXV0ZXQgZWluIEtyaWJiZWxuIGFscyBOYWNocmljaHQu
In0seyJpZCI6NTM2LCJjYXQiOiJrdXJpb3MiLCJxIjoiV2FzIMO8YmVybGllw59lbiAyMDEwIHJ1bmQgNy41MDAgS3VuZGVuIGVp
bmVzIGJyaXRpc2NoZW4gU3BpZWxlaMOkbmRsZXJzIHBlciBBR0IsIG9obmUgZXMgenUgbWVya2VuPyIsImEiOlsiSWhyZSB1bnN0
ZXJibGljaGUgU2VlbGUiLCJJaHIgZXJzdGdlYm9yZW5lcyBLaW5kIiwiRWluZSBOaWVyZSIsIklocmVuIFZvcm5hbWVuIl0sImZh
Y3QiOiJFcyB3YXIgZWluIEFwcmlsc2NoZXJ6IHZvbiBHYW1lc3RhdGlvbjogV2VyIG5pY2h0IHBlciBLbGljayB3aWRlcnNwcmFj
aCwgdHJhdCBkZW0gTGFkZW4gc2VpbmUgU2VlbGUgYWIuIE51ciBydW5kIDEyIFByb3plbnQgYmVtZXJrdGVuIGRpZSBLbGF1c2Vs
LiJ9LHsiaWQiOjUzNywiY2F0Ijoia3VyaW9zIiwicSI6IlJ1bmQgMTcuMDAwIOKAnnZlcmxvcmVuZeKAnCBHZWxkYsO2cnNlbiBp
biA0MCBMw6RuZGVybiAoMjAxOSk6IFdlbGNoZSB3dXJkZW4gw7ZmdGVyIHp1csO8Y2tnZWdlYmVuPyIsImEiOlsiRGllIG1pdCBt
ZWhyIEdlbGQgZHJpbiIsIkRpZSBnYW56IG9obmUgR2VsZCIsIkRpZSBtaXQgS29uZG9tIGRyaW4iLCJEaWUgbWl0IExvdHRvc2No
ZWluIGRyaW4iXSwiZmFjdCI6IkluIDM4IHZvbiA0MCBMw6RuZGVybiBnYWx0OiBqZSBtZWhyIEdlbGQsIGRlc3RvIGVocmxpY2hl
ciBkaWUgRmluZGVyLiBWaWVsZSBGYWNobGV1dGUgaGF0dGVuIGdlbmF1IGRhcyBHZWdlbnRlaWwgZXJ3YXJ0ZXQuIn1d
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
