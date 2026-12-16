// 4 gewinnt – Spielansicht (Rahmen, Timer usw. kommen aus match.js)
import { h, toast, nameTag, LOGO_SVG, beerIcon } from './ui.js';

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

export function createView(ctx) {
  let lastRendered = null;
  let sending = false;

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
  // kaum sichtbar ins Brett geprägt: die Sansibar-Säbel
  boardEl.append(h('div', { class: 'c4-mark', 'aria-hidden': 'true', html: LOGO_SVG }));
  // Bierflasche (in etwa jedem 2. Spiel) in einem Feld der oberen Hälfte: wessen Stein dort landet, bekommt sie
  let bottleEl = null;
  const bottleHint = h('p', { class: 'bottle-hint', hidden: true },
    beerIcon(), ' Wessen Stein auf der Bierflasche landet, bekommt +1 Bier.');
  ctx.area.append(boardEl, bottleHint);

  async function move(col) {
    const m = ctx.match;
    if (!m || m.status !== 'active' || m.turn !== ctx.me.id || sending) return;
    if (m.state.board[col] !== 0) { toast('Diese Spalte ist voll.'); return; }
    sending = true;
    await ctx.call('c4_move', { p_col: col });
    sending = false;
  }

  return {
    reviewable: true,
    marker: (n) => h('span', { class: `disc mini p${n}` }),
    isStale: (old, row) => Array.isArray(row.state.board) && Array.isArray(old.state.board) &&
      stones(row.state.board) < stones(old.state.board),
    resultDelay: (m) => (m.end_reason === 'win' ? 1400 : 300),
    bottleDelay: () => 420,   // erst den Stein fallen lassen
    status(m) {
      return m.turn === ctx.me.id ? h('b', {}, 'Du bist dran!') : h('span', {}, nameTag(ctx.opponent), ' ist dran…');
    },
    render(m) {
      const board = m.state.board;
      if (!Array.isArray(board)) return;
      const line = m.status === 'finished' && m.end_reason === 'win' ? winLine(board) : [];
      board.forEach((v, i) => {
        const cell = cells[i];
        if (!cell) return;
        const cls = 'c4-cell' + (v ? ` p${v}` : '') + (line.includes(i) ? ' win' : '') +
          (i === m.state.last && lastRendered && lastRendered[i] !== v ? ' drop' : '');
        if (cell.className !== cls) cell.className = cls;
      });
      lastRendered = board.slice();
      boardEl.classList.toggle('my-turn', m.status === 'active' && m.turn === ctx.me.id);
      const b = m.state.bottle;
      if (b && Number.isInteger(b.cell) && cells[b.cell]) {
        if (!bottleEl) { bottleEl = beerIcon('beer c4-beer', 'Bierflasche'); cells[b.cell].append(bottleEl); }
        bottleEl.classList.toggle('got', b.by != null);
        bottleHint.hidden = b.by != null || m.status !== 'active';
      }
    },
  };
}
