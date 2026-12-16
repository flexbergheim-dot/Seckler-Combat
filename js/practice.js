// Hüpf-Rennen alleine üben – zählt nicht, ohne Gegner und ohne Server.
// Nutzt dieselbe Spielansicht wie das echte Rennen (jump.js), nur mit einem „Übungs-Spiel“.
import { h, nameTag, closeAllModals, ts } from './ui.js';
import { S } from './core.js';
import { renderMain } from './app.js';
import * as jump from './jump.js';

const LIMIT = 180; // wie im echten Rennen: nach 3 Minuten ist Schluss
const BEST = 'sc_practice_best';
const secs = (ms) => `${(ms / 1000).toFixed(1).replace('.', ',')} s`;

export function startPractice() {
  if (S.game || S.inMatch) return;
  closeAllModals();
  const app = document.getElementById('app');
  S.practice = true;

  let m = null, view = null, ui = null, closed = false;
  const area = h('div', { class: 'game-area' });
  const status = h('div', { class: 'match-status' });
  const overlay = h('div', { class: 'result-overlay', hidden: true });
  const screen = h('div', { class: 'screen match practice' },
    h('div', { class: 'match-head' }, h('div', { class: 'side' }, nameTag(S.me)), h('span', { class: 'vs' }, 'ÜBUNG')),
    h('div', { class: 'match-tag friendly' }, 'Hüpf-Rennen · Übungsrunde – zählt nicht'),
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
    // kein Server: nur die Zielzeit interessiert
    rpc: async (name, args) => { if (name === 'jump_finish') finish(Number(args.p_ms)); return null; },
    call: async () => null,
    apply: () => {},
    rerender: () => { if (view && m) view.render(m); },
    refresh: () => {},
  };

  function newRace() {
    if (view) view.destroy();
    area.innerHTML = '';
    overlay.hidden = true;
    m = {
      id: 'practice', game: 'jump', p1: S.me.id, p2: null, status: 'active', ranked: false,
      state: {
        phase: 'race', seed: Math.floor(Math.random() * 2147483647), goal: 2100,
        start: new Date(Date.now() + S.timeOffset + 3500).toISOString(), seq: 0, hits: [],
      },
    };
    view = jump.createView(ctx);
    view.render(m);
  }

  function finish(ms) {
    if (closed || !m || m.status !== 'active') return;
    m = { ...m, status: 'finished' };
    view.render(m);
    let best = null;
    try { best = Number(localStorage.getItem(BEST)) || null; } catch { /* egal */ }
    const isBest = ms != null && (!best || ms < best);
    if (isBest) { try { localStorage.setItem(BEST, String(ms)); } catch { /* egal */ } }
    overlay.innerHTML = '';
    overlay.className = 'result-overlay ' + (ms != null ? 'win' : 'draw');
    overlay.append(h('div', { class: 'result-box' },
      h('h2', { class: 'long' }, ms != null ? 'IM ZIEL!' : 'ZEIT UM'),
      h('p', { class: 'pts' }, ms != null ? secs(ms) : 'Nach 3 Minuten ist Schluss.'),
      ms != null ? h('p', { class: 'muted' }, isBest ? 'Neue Übungs-Bestzeit! 🎉' : `Deine Übungs-Bestzeit: ${secs(best)}`) : null,
      h('p', { class: 'muted small' }, 'Übungsrunde – zählt nicht.'),
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost', onclick: () => exit() }, 'Fertig'),
        h('button', { class: 'btn', onclick: () => newRace() }, 'Nochmal'))));
    setTimeout(() => { if (!closed) overlay.hidden = false; }, 700);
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
  newRace();
}
