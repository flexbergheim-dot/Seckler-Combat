import { S, sb, rpc, sendChallenge, loadPlayers } from './app.js';
import { h, toast, nameTag, errorText, ts } from './ui.js';
import { TURN_SECONDS, AWAY_SECONDS } from './config.js';

const ROWS = 6, COLS = 7;
const stones = (b) => (b || []).reduce((n, v) => n + (v ? 1 : 0), 0);

function winLine(board) {
  const at = (r, c) => (r < 0 || r >= ROWS || c < 0 || c >= COLS ? -1 : board[r * COLS + c]);
  const dirs = [[0, 1], [1, 0], [1, 1], [1, -1]];
  for (let r = 0; r < ROWS; r++) for (let c = 0; c < COLS; c++) {
    const v = at(r, c);
    if (v <= 0) continue;
    for (const [dr, dc] of dirs) {
      if ([1, 2, 3].every((k) => at(r + k * dr, c + k * dc) === v)) {
        return [0, 1, 2, 3].map((k) => (r + k * dr) * COLS + (c + k * dc));
      }
    }
  }
  return [];
}

// Öffnet ein 4-gewinnt-Spiel. Gibt { destroy } zurück.
export function openConnect4(root, matchId, { onExit, onFinished }) {
  let m = null;
  let closed = false;
  let sending = false;
  let lastRendered = null;
  let headDone = false;
  let triedPlayers = false;
  let resultShown = false;
  let fails = 0;
  let beat = null;
  let ui = null;

  root.innerHTML = '';
  const head = h('div', { class: 'match-head' });
  const tag = h('div', { class: 'match-tag' });
  const status = h('div', { class: 'match-status' }, 'Lade Spiel…');
  const timerBar = h('div', { class: 'timer', hidden: true }, h('div', { class: 'timer-fill' }));
  const away = h('div', { class: 'away', hidden: true });
  const conn = h('div', { class: 'away', hidden: true }, 'Keine Verbindung… versuche es weiter.');
  const boardEl = h('div', { class: 'c4' });
  const cells = [];
  for (let c = 0; c < COLS; c++) {
    const col = h('button', { class: 'c4-col', 'aria-label': `Spalte ${c + 1}`, onclick: () => move(c) });
    for (let r = 0; r < ROWS; r++) {
      const cell = h('div', { class: 'c4-cell' }, h('div', { class: 'disc' }));
      cells[r * COLS + c] = cell;
      col.append(cell);
    }
    boardEl.append(col);
  }
  const surrenderBtn = h('button', { class: 'btn ghost small', onclick: surrender, hidden: true }, 'Aufgeben');
  const overlay = h('div', { class: 'result-overlay', hidden: true });

  const screen = h('div', { class: 'screen match' }, head, tag, status, timerBar, away, conn, boardEl,
    h('div', { class: 'match-foot' }, surrenderBtn), overlay);
  root.append(screen);

  const serverNow = () => Date.now() + S.timeOffset;
  const meIs1 = () => m.p1 === S.me.id;
  const oppId = () => (meIs1() ? m.p2 : m.p1);
  const playerOf = (id) => S.players.get(id);

  function apply(row, now) {
    if (closed || !row) return;
    if (now) { const t = ts(now); if (!Number.isNaN(t)) S.timeOffset = t - Date.now(); }
    if (m) {
      // Veraltete Live-Meldungen ignorieren (können nach einer neueren Antwort ankommen)
      if (m.status !== 'active' && row.status === 'active') return;
      if (!row.state || !Array.isArray(row.state.board)) row = { ...row, state: m.state };
      if (stones(row.state.board) < stones(m.state.board)) return;
    }
    if (!row.state || !Array.isArray(row.state.board)) return;
    m = row;
    render();
  }

  function render() {
    const p1 = playerOf(m.p1), p2 = playerOf(m.p2);
    const opp = playerOf(oppId()), me = S.me;
    if ((!p1 || !p2) && !triedPlayers) {
      triedPlayers = true;
      loadPlayers().then(() => { headDone = false; if (!closed && m) render(); }).catch(() => {});
    }
    screen.style.setProperty('--c1', p1 ? p1.color : '#fff');
    screen.style.setProperty('--c2', p2 ? p2.color : '#888');

    if (!headDone) {
      head.innerHTML = '';
      const side = (p, n) => h('div', { class: 'side' }, h('span', { class: `disc mini p${n}` }), nameTag(p));
      head.append(side(p1, 1), h('span', { class: 'vs' }, 'VS'), side(p2, 2));
      tag.textContent = m.ranked ? 'Wertungsspiel' : 'Freundschaftsspiel – zählt nicht';
      tag.className = 'match-tag ' + (m.ranked ? '' : 'friendly');
      headDone = !!(p1 && p2);
    }

    const board = m.state.board;
    const line = m.status === 'finished' && m.end_reason === 'win' ? winLine(board) : [];
    board.forEach((v, i) => {
      const cell = cells[i];
      if (!cell) return;
      const cls = 'c4-cell' + (v ? ` p${v}` : '') + (line.includes(i) ? ' win' : '') +
        (i === m.state.last && lastRendered && lastRendered[i] !== v ? ' drop' : '');
      if (cell.className !== cls) cell.className = cls;
    });
    lastRendered = board.slice();

    const myTurn = m.status === 'active' && m.turn === me.id;
    boardEl.classList.toggle('my-turn', myTurn);
    if (m.status === 'active') {
      status.innerHTML = '';
      status.append(myTurn ? h('b', {}, 'Du bist dran!') : h('span', {}, nameTag(opp), ' ist dran…'));
      surrenderBtn.hidden = false;
    } else {
      status.textContent = m.status === 'abandoned' ? 'Spiel abgebrochen' : 'Spiel vorbei';
      surrenderBtn.hidden = true;
      timerBar.hidden = true;
      away.hidden = true;
      conn.hidden = true;
      if (beat) { clearInterval(beat); beat = null; }
      showResult();
    }
    tick();
  }

  function tick() {
    if (closed || !m || m.status !== 'active') return;
    const deadline = ts(m.turn_deadline);
    if (!Number.isNaN(deadline)) {
      const left = Math.max(0, (deadline - serverNow()) / 1000);
      timerBar.hidden = false;
      const fill = timerBar.firstChild;
      fill.style.width = `${Math.min(100, (left / TURN_SECONDS) * 100)}%`;
      fill.classList.toggle('low', left < 6);
    }
    const oppSeen = ts(meIs1() ? m.p2_seen : m.p1_seen);
    const gone = (serverNow() - oppSeen) / 1000;
    if (gone > 10) {
      away.hidden = false;
      away.textContent = `${playerOf(oppId())?.name || 'Gegner'} ist kurz weg… noch ${Math.max(0, Math.ceil(AWAY_SECONDS - gone))} s, dann hast du gewonnen.`;
    } else away.hidden = true;
  }

  async function refresh() {
    if (closed) return;
    try {
      const res = await rpc('check_match', { p_token: S.token, p_match: matchId });
      fails = 0;
      conn.hidden = true;
      apply(res.match, res.now);
    } catch (e) {
      if (/unknown_match|not_logged_in/.test(e.message)) { toast(errorText(e)); exit(); return; }
      fails += 1;
      if (fails >= 2 && m && m.status === 'active') conn.hidden = false;
    }
  }

  async function move(col) {
    if (!m || m.status !== 'active' || m.turn !== S.me.id || sending) return;
    if (m.state.board[col] !== 0) { toast('Diese Spalte ist voll.'); return; }
    sending = true;
    try {
      const res = await rpc('c4_move', { p_token: S.token, p_match: matchId, p_col: col });
      apply(res.match, res.now);
      if (res.error) toast(errorText(res.error));
    } catch (e) {
      toast(errorText(e));
      refresh();
    }
    sending = false;
  }

  async function surrender() {
    if (!confirm('Wirklich aufgeben? Dein Gegner gewinnt dann.')) return;
    try { await rpc('surrender', { p_token: S.token, p_match: matchId }); } catch (e) { toast(errorText(e)); }
    refresh();
  }

  function showResult() {
    if (resultShown) return;
    resultShown = true;
    onFinished && onFinished();
    const me = S.me.id;
    const opp = playerOf(oppId());
    const friendly = 'Freundschaftsspiel – zählt nicht';
    let title, cls, text;
    if (m.status === 'abandoned') { title = 'ABGEBROCHEN'; cls = 'draw'; text = 'Beide waren zu lange weg – zählt nicht'; }
    else if (m.is_draw) { title = 'UNENTSCHIEDEN'; cls = 'draw'; text = m.ranked ? '+1 Punkt' : friendly; }
    else if (m.winner === me) { title = 'SIEG!'; cls = 'win'; text = m.ranked ? '+3 Punkte' : friendly; }
    else { title = 'NIEDERLAGE'; cls = 'loss'; text = m.ranked ? '0 Punkte' : friendly; }
    const reasons = {
      left: m.winner === me ? `${opp?.name || 'Dein Gegner'} war zu lange weg.` : 'Du warst zu lange weg.',
      surrender: m.winner === me ? `${opp?.name || 'Dein Gegner'} hat aufgegeben.` : 'Du hast aufgegeben.',
    };
    overlay.innerHTML = '';
    overlay.className = 'result-overlay ' + cls;
    overlay.append(h('div', { class: 'result-box' },
      h('h2', {}, title),
      reasons[m.end_reason] ? h('p', {}, reasons[m.end_reason]) : null,
      h('p', { class: 'pts' }, text),
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost', onclick: () => exit() }, 'Zur Lobby'),
        opp ? h('button', { class: 'btn', onclick: () => { exit(); sendChallenge(opp, 'connect4'); } }, 'Revanche') : null)));
    const delay = m.end_reason === 'win' ? 1400 : 300;
    setTimeout(() => { if (!closed) overlay.hidden = false; }, delay);
  }

  // Zurück-Taste (Android): während des Spiels nicht versehentlich die App verlassen
  if (history.state && history.state.sc === 'match') history.replaceState({ sc: 'match' }, '');
  else history.pushState({ sc: 'match' }, '');
  const onPop = () => {
    if (closed) return;
    if (m && m.status === 'active') {
      history.pushState({ sc: 'match' }, '');
      toast('Zum Verlassen erst „Aufgeben“ tippen.');
    } else exit(true);
  };
  window.addEventListener('popstate', onPop);

  // Live-Updates + Herzschlag alle 3 Sekunden + Anzeige-Takt
  const channel = sb.channel('match-' + matchId)
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'matches', filter: `id=eq.${matchId}` },
      (p) => apply(p.new))
    .subscribe();
  beat = setInterval(refresh, 3000);
  ui = setInterval(tick, 250);
  const onVis = () => { if (!document.hidden) refresh(); };
  document.addEventListener('visibilitychange', onVis);
  refresh();

  function destroy() {
    if (closed) return;
    closed = true;
    if (beat) clearInterval(beat);
    clearInterval(ui);
    document.removeEventListener('visibilitychange', onVis);
    window.removeEventListener('popstate', onPop);
    sb.removeChannel(channel);
  }

  function exit(fromBackButton) {
    if (closed) return;
    destroy();
    if (!fromBackButton && history.state && history.state.sc === 'match') history.back();
    onExit();
  }

  return { destroy };
}
