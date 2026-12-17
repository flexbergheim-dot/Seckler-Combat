// Gemeinsamer Zustand und Datenzugriff für alle Teile der App
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.1/+esm';
import { SUPABASE_URL, SUPABASE_KEY } from './config.js';
import { setCrown } from './ui.js';

export const sb = createClient(SUPABASE_URL, SUPABASE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

export const S = {
  token: localStorage.getItem('sc_token'),
  me: null,
  players: new Map(), // alle Spieler, auch gelöschte („Ehemaliger Spieler“) für alte Spiele
  online: new Map(),  // player_id -> status ('lobby' | 'playing')
  tab: 'lobby',
  pages: [],          // geöffnete Unterseiten (Profil, Admin, Spiel-Regeln …), oberste zuletzt
  inMatch: null,      // match id
  matchOver: false,   // Ergebnis wird gerade angezeigt
  game: null,         // laufendes Spiel ({ destroy })
  practice: false,    // Übungsrunde läuft (Hüpf-Rennen oder Nicklas sucht)
  ignorePop: false,   // nächstes „Zurück“ der Übung nicht als Seite-schließen werten
  incoming: null,     // { id, close, timer }
  outgoing: null,     // { id, close, timer, opponent }
  handled: new Set(), // schon angezeigte Herausforderungen
  presenceOk: null,   // null = verbindet, true = ok, false = gestört
  timeOffset: 0,
  lobbyChannel: null,
  challengeChannel: null,
  // Seasons, Bier (in der Datenbank „Tokens“), Shop
  tokens: null,       // Bier-Kontostand (null = noch nicht geladen)
  isAdmin: false,
  seasonNum: null,    // laufende Season (null = gerade keine, z. B. zwischen zwei Seasons)
  seasons: [],        // alle Seasons, aufsteigend
  items: [],          // alle Emojis aus dem Shop (auch ausverkaufte)
  ownedIds: new Set(),
  owned: [],          // meine Emojis (Zeilen aus shop_items)
  announcement: null, // aktuelle Ankündigung des Admins
  renames: [],        // Namens-/Emoji-Wechsel der letzten 24 Stunden (Hinweis in der Lobby)
};

export async function rpc(name, args) {
  const { data, error } = await sb.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

// Kleine Ereignis-Weiche: Teile der App sagen sich gegenseitig Bescheid
// ('status' = Bier/Season geändert, 'shop' = Emojis geändert)
const listeners = new Map();
export function on(evt, fn) {
  if (!listeners.has(evt)) listeners.set(evt, new Set());
  listeners.get(evt).add(fn);
  return () => listeners.get(evt).delete(fn);
}
export function emit(evt, data) {
  for (const fn of listeners.get(evt) || []) {
    try { fn(data); } catch (e) { console.error(e); }
  }
}

// ---------------------------------------------------------------------
// Spieler
// ---------------------------------------------------------------------
export const livePlayers = () => [...S.players.values()].filter((p) => !p.deleted_at);

let lastPlayerLoad = 0;
export const playersAge = () => Date.now() - lastPlayerLoad;
export async function loadPlayers() {
  lastPlayerLoad = Date.now();
  const { data, error } = await sb.from('players').select('id,name,emoji,color,is_admin,deleted_at').order('name');
  if (error) throw error;
  S.players = new Map(data.map((p) => [p.id, p]));
  if (S.me) S.me = S.players.get(S.me.id) || S.me;
}

// Namens-/Emoji-Wechsel der letzten 24 Stunden (älteste zuerst). true = hat sich etwas geändert
let renamesSig = '';
export async function loadRenames() {
  const since = new Date(Date.now() + S.timeOffset - 24 * 3600 * 1000).toISOString();
  const { data, error } = await sb.from('renames').select('id,player_id,old_name,old_emoji,created_at')
    .gte('created_at', since).order('created_at').order('id');
  if (error) throw error;
  S.renames = data || [];
  const sig = S.renames.map((r) => r.id).join();
  const changed = sig !== renamesSig;
  renamesSig = sig;
  return changed;
}

// ---------------------------------------------------------------------
// Bier, Admin, Seasons
// ---------------------------------------------------------------------
export async function loadStatus() {
  const st = await rpc('app_status', { p_token: S.token });
  const changed = st.tokens !== S.tokens || !!st.is_admin !== S.isAdmin || st.season !== S.seasonNum;
  const seasonChanged = st.season !== S.seasonNum;
  S.tokens = Number(st.tokens) || 0;
  S.isAdmin = !!st.is_admin;
  S.seasonNum = st.season ?? null;
  if (seasonChanged) await loadSeasons().catch(() => {});
  if (changed) emit('status', { seasonChanged });
  return st;
}

export function setTokens(n) {
  if (n == null || n === S.tokens) return;
  S.tokens = Number(n) || 0;
  emit('status', { seasonChanged: false });
}

export async function loadSeasons() {
  const { data, error } = await sb.from('seasons').select('*').order('num');
  if (error) throw error;
  S.seasons = data || [];
  // Krone: Sieger der zuletzt beendeten Season (bis zur nächsten Siegerehrung)
  const last = [...S.seasons].reverse().find((s) => s.closed_at && s.trophies && s.champion);
  setCrown(last ? last.champion : null);
  return S.seasons;
}

export const seasonByNum = (n) => S.seasons.find((s) => s.num === n) || null;
export const lastSeason = () => S.seasons[S.seasons.length - 1] || null;
// Seit Season 1 läuft alles „richtig“ (vorher: Beta)
export const isBeta = () => !S.seasons.some((s) => s.num >= 1);
// Die Season, um die es gerade geht: die laufende, sonst die zuletzt begonnene
export const focusSeason = () => seasonByNum(S.seasonNum) || lastSeason();

export async function loadAnnouncement() {
  const { data, error } = await sb.from('announcements').select('id,text,created_at')
    .eq('active', true).order('id', { ascending: false }).limit(1);
  if (error) throw error;
  const a = (data && data[0]) || null;
  const changed = (a && a.id) !== (S.announcement && S.announcement.id);
  S.announcement = a;
  return changed;
}

// ---------------------------------------------------------------------
// Emojis aus dem Shop
// ---------------------------------------------------------------------
// je teurer, desto größer (wie private.emoji_tier in der Datenbank)
export function tierOf(item) {
  if (!item) return 1;
  if (item.kind === 'prize' || item.price >= 10) return 4;
  if (item.price >= 5) return 3;
  if (item.price >= 3) return 2;
  return 1;
}

export async function loadShop() {
  const [items, own] = await Promise.all([
    sb.from('shop_items').select('*').order('sort').order('id'),
    S.me ? sb.from('owned_emojis').select('item_id').eq('player_id', S.me.id) : { data: [] },
  ]);
  if (items.error) throw items.error;
  if (own.error) throw own.error;
  S.items = items.data || [];
  S.ownedIds = new Set((own.data || []).map((o) => o.item_id));
  S.owned = S.items.filter((i) => S.ownedIds.has(i.id))
    .sort((a, b) => tierOf(a) - tierOf(b) || a.price - b.price || a.sort - b.sort || a.id - b.id);
  emit('shop');
  return S.owned;
}

// Emojis eines anderen Spielers (für sein Profil)
export async function ownedBy(playerId) {
  const { data, error } = await sb.from('owned_emojis').select('item_id, acquired_at').eq('player_id', playerId);
  if (error) throw error;
  if (!S.items.length) await loadShop().catch(() => {});
  const ids = new Set((data || []).map((o) => o.item_id));
  return S.items.filter((i) => ids.has(i.id)).sort((a, b) => tierOf(a) - tierOf(b) || a.price - b.price || a.id - b.id);
}
