import { S, sb, rpc, sendChallenge } from './app.js';
import { h, toast, nameTag, errorText } from './ui.js';
import { TURN_SECONDS, AWAY_SECONDS } from './config.js';

const ROWS = 6, COLS = 7;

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

export function openConnect4(root, matchId, onExit) {
  let m = null;
  let closed = false;
  let sending = false;
  let lastRendered = null;
  let resultShown = false;

  root.innerHTML = '';
  const head = h('div', { class: 'match-head' });
  const tag = h('div', { class: 'match-tag' });
  const status = h('div', { class: 'match-status' });
  const timerBar = h('div', { class: 'timer' }, h('div', { class: 'timer-fill' }));
  const away = h('div', { class: 'away', hidden: true });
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
  const surrenderBtn = h('button', { class: 'btn ghost small', onclick: surrender }, 'Aufgeben');
  const overlay = h('div', { class: 'result-overlay', hidden: true });

  const screen = h('div', { class: 'screen match' }, head, tag, status, timerBar, away, boardEl,
    h('div', { class: 'match-foot' }, surrenderBtn), overlay);
  root.append(screen);

  const serverNow = () => Date.now() + S.timeOffset;
  const meIs1 = () => m.p1 === S.me.id;
  const oppId = () => (meIs1() ? m.p2 : m.p1);
  const playerOf = (id) => S.players.get(id);

  function apply(row, now) {
    if (closed || !row) return;
    if (now) S.timeOffset = Date.parse(now) - Date.now();
    m = row;
    render();
  }

  function render() {
    const p1 = playerOf(m.p1), p2 = playerOf(m.p2);
    const opp = playerOf(oppId()), me = S.me;
    screen.style.setProperty('--c1', p1 ? p1.color : '#fff');
    screen.style.setProperty('--c2', p2 ? p2.color : '#888');

    if (!lastRendered) {
      head.innerHTML = '';
      const side = (p, n) => h('div', { class: 'side' },
        h('span', { class: `disc mini p${n}` }), nameTag(p));
      head.append(side(p1, 1), h('span', { class: 'vs' }, 'VS'), side(p2, 2));
      tag.textContent = m.ranked ? 'Wertungsspiel' : 'Freundschaftsspiel – zählt nicht';
      tag.className = 'match-tag ' + (m.ranked ? '' : 'friendly');
    }

    const board = m.state.board;
    const line = m.status === 'finished' ? winLine(board) : [];
    board.forEach((v, i) => {
      const cell = cells[i];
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
      status.textContent = 'Spiel vorbei';
      surrenderBtn.hidden = true;
      timerBar.hidden = true;
      away.hidden = true;
      showResult();
    }
    tick();
  }

  function tick() {
    if (closed || !m || m.status !== 'active') return;
    const left = Math.max(0, (Date.parse(m.turn_deadline) - serverNow()) / 1000);
    timerBar.hidden = false;
    const fill = timerBar.firstChild;
    fill.style.width = `${Math.min(100, (left / TURN_SECONDS) * 100)}%`;
    fill.classList.toggle('low', left < 6);

    const oppSeen = Date.parse(meIs1() ? m.p2_seen : m.p1_seen);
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
      apply(res.match, res.now);
    } catch (e) {
      if (/unknown_match|not_logged_in/.test(e.message)) { toast(errorText(e)); exit(); }
    }
  }

  async function move(col) {
    if (!m || m.status !== 'active' || m.turn !== S.me.id || sending) return;
    if (m.state.board[col] !== 0) { toast('Diese Spalte ist voll.'); return; }
    sending = true;
    try {
      const res = await rpc('c4_move', { p_token: S.token, p_match: matchId, p_col: col });
      apply(res.match, res.now);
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
    const me = S.me.id;
    const opp = playerOf(oppId());
    let title, cls, text;
    if (m.is_draw) { title = 'UNENTSCHIEDEN'; cls = 'draw'; text = m.ranked ? '+1 Punkt' : 'Freundschaftsspiel – zählt nicht'; }
    else if (m.winner === me) { title = 'SIEG!'; cls = 'win'; text = m.ranked ? '+3 Punkte' : 'Freundschaftsspiel – zählt nicht'; }
    else { title = 'NIEDERLAGE'; cls = 'loss'; text = m.ranked ? '0 Punkte' : 'Freundschaftsspiel – zählt nicht'; }
    const reasons = {
      left: m.winner === me ? `${opp?.name} ist nicht zurückgekommen.` : 'Du warst zu lange weg.',
      surrender: m.winner === me ? `${opp?.name} hat aufgegeben.` : 'Du hast aufgegeben.',
    };
    overlay.innerHTML = '';
    overlay.className = 'result-overlay ' + cls;
    overlay.append(h('div', { class: 'result-box' },
      h('h2', {}, title),
      reasons[m.end_reason] ? h('p', {}, reasons[m.end_reason]) : null,
      h('p', { class: 'pts' }, text),
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost', onclick: exit }, 'Zur Lobby'),
        opp ? h('button', { class: 'btn', onclick: () => { exit(); sendChallenge(opp, 'connect4'); } }, 'Revanche') : null)));
    setTimeout(() => { if (!closed) overlay.hidden = false; }, line4Delay());
  }
  const line4Delay = () => (m.end_reason === 'win' ? 1400 : 300);

  // Live-Updates + Herzschlag alle 3 Sekunden + Anzeige-Takt
  const channel = sb.channel('match-' + matchId)
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'matches', filter: `id=eq.${matchId}` },
      (p) => apply(p.new))
    .subscribe();
  const beat = setInterval(refresh, 3000);
  const ui = setInterval(tick, 250);
  const onVis = () => { if (!document.hidden) refresh(); };
  document.addEventListener('visibilitychange', onVis);
  refresh();

  function exit() {
    if (closed) return;
    closed = true;
    clearInterval(beat);
    clearInterval(ui);
    document.removeEventListener('visibilitychange', onVis);
    sb.removeChannel(channel);
    onExit();
  }
}
