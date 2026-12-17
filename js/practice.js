// Alleine üben (Hüpf-Rennen, Nicklas sucht) – zählt nicht, ohne Gegner und ohne Server.
// Nutzt dieselbe Spielansicht wie das echte Spiel (jump.js bzw. hide.js), nur mit einem „Übungs-Spiel“.
import { h, nameTag, closeAllModals, ts, raceSecs } from './ui.js';
import { S } from './core.js';
import { renderMain } from './app.js';
import { GAMES } from './config.js';
import * as jump from './jump.js';
import * as hide from './hide.js';

const LIMIT = 180; // wie im echten Spiel: nach 3 Minuten ist Schluss
// Bestwert beim Üben: Hüpf-Rennen schnellste Zeit, Nicklas sucht längstes Versteck (ms)
const BEST = { jump: 'sc_practice_best', hide: 'sc_practice_best_hide' };

export function startPractice(game = 'jump') {
  if (S.game || S.inMatch || !BEST[game]) return;
  closeAllModals();
  const app = document.getElementById('app');
  const g = GAMES.find((x) => x.id === game);
  S.practice = true;

  let m = null, view = null, ui = null, closed = false;
  const area = h('div', { class: 'game-area' });
  const status = h('div', { class: 'match-status' });
  const overlay = h('div', { class: 'result-overlay', hidden: true });
  const screen = h('div', { class: 'screen match practice' },
    h('div', { class: 'match-head' }, h('div', { class: 'side' }, nameTag(S.me)), h('span', { class: 'vs' }, 'ÜBUNG')),
    h('div', { class: 'match-tag friendly' }, `${g.name} · Übungsrunde – zählt nicht`),
    status, area,
    h('div', { class: 'match-foot' }, h('button', { class: 'btn ghost small', onclick: () => exit() }, 'Beenden')),
    overlay);
  app.innerHTML = '';
  app.append(screen);
  window.scrollTo(0, 0);

  const ctx = {
    practice: true,
    area,
    serverNow: () => Date.now() + S.timeOffset,
    playerOf: (id) => S.players.get(id),
    get me() { return S.me; },
    get match() { return m; },
    opponent: null,
    // kein Server: nur die Zielzeit bzw. „entdeckt nach …“ interessiert
    rpc: async (name, args) => {
      if (name === 'jump_finish' || name === 'hide_found') finish(Number(args.p_ms));
      return null;
    },
    call: async () => null,
    apply: () => {},
    rerender: () => { if (view && m) view.render(m); },
    refresh: () => {},
  };

  function newRound() {
    if (view) view.destroy();
    area.innerHTML = '';
    overlay.hidden = true;
    const start = new Date(Date.now() + S.timeOffset + 3500).toISOString();
    const seed = Math.floor(Math.random() * 2147483647);
    m = {
      id: 'practice', game, p1: S.me.id, p2: null, status: 'active', ranked: false, winner: null, is_draw: false,
      state: game === 'jump'
        ? { phase: 'race', seed, goal: 2100, start, seq: 0, hits: [] }
        : { phase: 'run', seed, start, seq: 0, chests: [], hits: [], f1: null, f2: null },
    };
    view = (game === 'jump' ? jump : hide).createView(ctx);
    view.render(m);
  }

  // ms: Zielzeit (Hüpf-Rennen) bzw. so lange war man versteckt (Nicklas sucht); null = 3 Minuten um
  function finish(ms) {
    if (closed || !m || m.status !== 'active') return;
    const done = ms != null && Number.isFinite(ms);
    m = game === 'hide'
      ? { ...m, status: 'finished', end_reason: done ? 'win' : 'time', is_draw: !done, state: { ...m.state, f1: done ? ms : null } }
      : { ...m, status: 'finished' };
    view.render(m);
    let best = null;
    try { best = Number(localStorage.getItem(BEST[game])) || null; } catch { /* egal */ }
    // Hüpf-Rennen: schneller ist besser · Nicklas sucht: länger versteckt ist besser (3 Minuten = ganz durch)
    const value = game === 'hide' ? (done ? ms : LIMIT * 1000) : ms;
    const isBest = value != null && (!best || (game === 'hide' ? value > best : value < best));
    if (isBest) { try { localStorage.setItem(BEST[game], String(value)); } catch { /* egal */ } }
    const fmt = game === 'hide' ? hide.hiddenText : raceSecs;
    let title, cls, line;
    if (game === 'hide') {
      title = done ? 'ENTDECKT!' : 'GESCHAFFT!';
      cls = done ? 'draw' : 'win';
      line = done ? `${fmt(ms)} versteckt` : '3 Minuten versteckt – Nicklas hat dich nicht entdeckt.';
    } else {
      title = done ? 'IM ZIEL!' : 'ZEIT UM';
      cls = done ? 'win' : 'draw';
      line = done ? fmt(ms) : 'Nach 3 Minuten ist Schluss.';
    }
    const bestText = game === 'hide'
      ? (isBest ? 'Dein längstes Übungs-Versteck! 🎉' : `Dein längstes Übungs-Versteck: ${fmt(best)}`)
      : (isBest ? 'Neue Übungs-Bestzeit! 🎉' : `Deine Übungs-Bestzeit: ${fmt(best)}`);
    overlay.innerHTML = '';
    overlay.className = 'result-overlay ' + cls;
    overlay.append(h('div', { class: 'result-box' },
      h('h2', { class: 'long' }, title),
      h('p', { class: 'pts' }, line),
      done || game === 'hide' ? h('p', { class: 'muted' }, bestText) : null,
      h('p', { class: 'muted small' }, 'Übungsrunde – zählt nicht.'),
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost', onclick: () => exit() }, 'Fertig'),
        h('button', { class: 'btn', onclick: () => newRound() }, 'Nochmal'))));
    // Nicklas sucht: erst die Enthüllung in Zeitlupe, dann das Ergebnis
    const delay = (view.resultDelay && game === 'hide' ? view.resultDelay(m) : null) ?? 700;
    setTimeout(() => { if (!closed && m.status === 'finished') overlay.hidden = false; }, delay);
  }

  ui = setInterval(() => {
    if (closed || !m || m.status !== 'active') return;
    status.replaceChildren(view.status(m));
    view.tick(m);
    const start = ts(m.state.start);
    if (!Number.isNaN(start) && ctx.serverNow() - start > LIMIT * 1000) finish(null);
  }, 250);

  // Zurück-Taste beendet die Übung
  history.pushState({ sc: 'practice' }, '');
  const onPop = () => exit(true);
  window.addEventListener('popstate', onPop);

  function destroy() {
    if (closed) return;
    closed = true;
    clearInterval(ui);
    window.removeEventListener('popstate', onPop);
    if (view) view.destroy();
    S.practice = false;
    if (S.game === handle) S.game = null;
  }

  function exit(fromBack) {
    if (closed) return;
    destroy();
    if (!fromBack && history.state && history.state.sc === 'practice') {
      S.ignorePop = true; // dieses „Zurück“ soll nicht auch noch die Spielseite schließen
      history.back();
    }
    renderMain();
  }

  const handle = { destroy };
  S.game = handle;
  newRound();
}
