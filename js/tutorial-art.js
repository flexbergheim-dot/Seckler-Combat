// Bilder für die Tutorials (kleine SVG-Szenen, die Bewegung kommt aus style.css: .tut-…)
const ME = '#4DABF7';     // „du“
const OPP = '#FF6B6B';    // „Gegner“
const PAPER = '#fbfaf6';
const INK = '#111';
const GOLD = '#f2c94c';
let uid = 0;

const svg = (body, { paper = false } = {}) =>
  `<svg class="tut-svg" viewBox="0 0 240 150" aria-hidden="true">` +
  (paper ? `<rect width="240" height="150" rx="10" fill="${PAPER}"/>` : '') + body + `</svg>`;
const text = (x, y, s, { size = 11, fill = '#fff', weight = 700, cls = '', anchor = 'middle' } = {}) =>
  `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${anchor}" class="${cls}" font-family="-apple-system, Segoe UI, Roboto, sans-serif">${s}</text>`;
const emoji = (x, y, e, size = 16, cls = '') =>
  `<text x="${x}" y="${y}" font-size="${size}" text-anchor="middle" dominant-baseline="central" class="${cls}">${e}</text>`;

// ---------- 4 gewinnt ----------
function c4Board(discs, { x0 = 57, y0 = 36, extra = '' } = {}) {
  let s = `<rect x="${x0}" y="${y0}" width="126" height="108" rx="8" fill="#0b0b0b" stroke="#fff" stroke-width="2.5"/>`;
  for (let r = 0; r < 6; r++) for (let c = 0; c < 7; c++) {
    const d = discs[`${r},${c}`];
    const cx = x0 + 9 + 18 * c, cy = y0 + 9 + 18 * r;
    s += `<circle cx="${cx}" cy="${cy}" r="7" fill="#1d1d1d"/>`;
    if (d) s += disc(cx, cy, d);
  }
  return s + extra;
}
const disc = (cx, cy, who, cls = '', r = 7) => who === 'me'
  ? `<circle class="${cls}" cx="${cx}" cy="${cy}" r="${r}" fill="${ME}"/>`
  : `<g class="${cls}"><circle cx="${cx}" cy="${cy}" r="${r}" fill="${OPP}"/><circle cx="${cx}" cy="${cy}" r="${r * 0.55}" fill="#000"/><circle cx="${cx}" cy="${cy}" r="${r * 0.35}" fill="${OPP}"/></g>`;
const cellXY = (r, c, x0 = 57, y0 = 36) => [x0 + 9 + 18 * c, y0 + 9 + 18 * r];

function c4Drop() {
  const discs = { '5,2': 'me', '5,3': 'opp', '5,4': 'me', '4,3': 'opp', '5,1': 'opp' };
  const [x, y] = cellXY(4, 4);
  return svg(c4Board(discs) +
    `<rect class="tut-col" x="${x - 9}" y="36" width="18" height="108" rx="4" fill="#fff" opacity="0.12"/>` +
    disc(x, y, 'me', 'tut-drop') +
    emoji(x, 18, '👇', 18, 'tut-tap'));
}

function c4Turns() {
  return svg(
    `<circle class="tut-turn-a" cx="70" cy="58" r="25" fill="none" stroke="#fff" stroke-width="2.5"/>` +
    `<circle class="tut-turn-b" cx="170" cy="58" r="25" fill="none" stroke="#fff" stroke-width="2.5"/>` +
    disc(70, 58, 'me', '', 17) + disc(170, 58, 'opp', '', 17) +
    text(70, 101, 'Du') + text(170, 101, 'Gegner') + text(120, 64, '⇄', { size: 22, fill: '#8a8a8a' }) +
    `<rect x="40" y="114" width="160" height="8" rx="4" fill="#2a2a2a"/>` +
    `<rect class="tut-timer" x="40" y="114" width="160" height="8" rx="4" fill="#fff"/>` +
    text(120, 140, '20 Sekunden pro Zug', { size: 10, fill: '#8a8a8a', weight: 600 }));
}

function c4Four() {
  const discs = { '5,0': 'opp', '5,1': 'me', '5,2': 'opp', '5,3': 'opp', '4,3': 'me', '5,4': 'me', '4,4': 'opp', '3,4': 'opp', '4,2': 'me', '3,3': 'me', '2,4': 'me', '5,5': 'opp' };
  const win = [[5, 1], [4, 2], [3, 3], [2, 4]];
  let s = c4Board(discs);
  for (const [r, c] of win) { const [x, y] = cellXY(r, c); s += `<circle class="tut-win" cx="${x}" cy="${y}" r="7" fill="none" stroke="#fff" stroke-width="2.5"/>`; }
  const [ax, ay] = cellXY(5, 1), [bx, by] = cellXY(2, 4);
  s += `<line class="tut-line" x1="${ax}" y1="${ay}" x2="${bx}" y2="${by}" stroke="#fff" stroke-width="3" stroke-linecap="round"/>`;
  s += emoji(212, 40, '🎉', 22, 'tut-pop');
  return svg(s);
}

function c4Full() {
  const discs = {};
  for (let r = 0; r < 6; r++) for (let c = 0; c < 7; c++) discs[`${r},${c}`] = ((Math.floor(c / 2) + r) % 2) ? 'opp' : 'me';
  return svg(c4Board(discs) +
    `<g class="tut-pop"><rect x="70" y="72" width="100" height="36" rx="10" fill="#000" stroke="#fff" stroke-width="2"/>` +
    text(120, 95, '🤝 Unentschieden', { size: 11 }) + `</g>`);
}

// ---------- Schiffe versenken ----------
const BS = { x0: 64, y0: 18, s: 14 };
const bsCell = (r, c) => [BS.x0 + c * BS.s, BS.y0 + r * BS.s];
function bsGrid({ border = '#fff', cell = '#1c1c1c' } = {}) {
  let s = `<rect x="${BS.x0 - 4}" y="${BS.y0 - 4}" width="${8 * BS.s + 6}" height="${8 * BS.s + 6}" rx="7" fill="#0b0b0b" stroke="${border}" stroke-width="2.5"/>`;
  for (let r = 0; r < 8; r++) for (let c = 0; c < 8; c++) {
    const [x, y] = bsCell(r, c);
    s += `<rect x="${x}" y="${y}" width="${BS.s - 2}" height="${BS.s - 2}" rx="2" fill="${cell}"/>`;
  }
  return s;
}
const bsShip = (cells, cls = '', fill = '#fff') => `<g class="${cls}">` + cells.map(([r, c]) => {
  const [x, y] = bsCell(r, c);
  return `<rect x="${x}" y="${y}" width="${BS.s - 2}" height="${BS.s - 2}" rx="2" fill="${fill}"/>`;
}).join('') + `</g>`;
const bsMark = (r, c, kind, cls = '') => {
  const [x, y] = bsCell(r, c), m = (BS.s - 2) / 2;
  if (kind === 'miss') return `<circle class="${cls}" cx="${x + m}" cy="${y + m}" r="2.6" fill="#8a8a8a"/>`;
  return `<g class="${cls}"><rect x="${x}" y="${y}" width="${BS.s - 2}" height="${BS.s - 2}" rx="2" fill="#fff"/>` +
    `<path d="M${x + 3} ${y + 3} L${x + 9} ${y + 9} M${x + 9} ${y + 3} L${x + 3} ${y + 9}" stroke="#000" stroke-width="2" stroke-linecap="round"/></g>`;
};
const crosshair = (cls) => `<g class="${cls}"><circle cx="0" cy="0" r="9" fill="none" stroke="${ME}" stroke-width="2"/>` +
  `<path d="M-13 0 H-5 M5 0 H13 M0 -13 V-5 M0 5 V13" stroke="${ME}" stroke-width="2" stroke-linecap="round"/></g>`;

function bsPlace() {
  const ships = bsShip([[1, 1], [1, 2], [1, 3], [1, 4]]) + bsShip([[0, 6], [1, 6], [2, 6]]) + bsShip([[4, 0], [4, 1], [4, 2]]) + bsShip([[5, 7], [6, 7]]);
  const [zx, zy] = bsCell(5, 1);
  return svg(bsGrid() + ships +
    `<rect class="tut-zone" x="${zx - 1}" y="${zy - 1}" width="${4 * BS.s}" height="${3 * BS.s}" rx="3" fill="none" stroke="${OPP}" stroke-width="1.5" stroke-dasharray="3 2"/>` +
    bsShip([[6, 2], [6, 3]], 'tut-slide') +
    text(205, 75, '1 Feld', { size: 9, fill: OPP }) + text(205, 87, 'Abstand', { size: 9, fill: OPP }));
}

function bsShoot() {
  return svg(bsGrid({ border: '#69db7c', cell: '#262626' }) + bsMark(1, 1, 'miss') + bsMark(5, 6, 'miss') + bsMark(3, 4, 'hit') +
    bsMark(6, 2, 'miss', 'tut-splash') +
    `<circle class="tut-ripple" cx="${bsCell(6, 2)[0] + 6}" cy="${bsCell(6, 2)[1] + 6}" r="6" fill="none" stroke="#8a8a8a" stroke-width="1.5"/>` +
    `<g transform="translate(${bsCell(6, 2)[0] + 6} ${bsCell(6, 2)[1] + 6})">${crosshair('tut-aim')}</g>` +
    text(206, 116, 'Daneben', { size: 10, fill: '#8a8a8a', cls: 'tut-late' }));
}

function bsHit() {
  const [ax, ay] = bsCell(3, 4);
  return svg(bsGrid({ border: '#69db7c', cell: '#262626' }) + bsMark(1, 1, 'miss') + bsMark(6, 6, 'miss') +
    bsMark(3, 4, 'hit', 'tut-hit1') + bsMark(3, 5, 'hit', 'tut-hit2') +
    `<g transform="translate(${ax + 6} ${ay + 6})">${crosshair('tut-aim2')}</g>` +
    text(206, 56, 'Treffer!', { size: 11, cls: 'tut-hit1' }) + text(206, 72, 'Nochmal!', { size: 11, fill: '#69db7c', cls: 'tut-hit1' }));
}

function bsSunk() {
  const cells = [[2, 2], [2, 3], [2, 4]];
  return svg(bsGrid({ cell: '#262626' }) + bsMark(5, 1, 'miss') + bsMark(4, 6, 'miss') + bsMark(0, 7, 'miss') +
    cells.map(([r, c]) => bsMark(r, c, 'hit')).join('') +
    bsShip(cells, 'tut-sink', '#888') +
    text(120, 128, 'Versenkt!', { size: 13, cls: 'tut-late' }) + emoji(210, 40, '🏆', 24, 'tut-pop'));
}

// ---------- Quiz ----------
function phone(x, who, pick) {
  let s = `<rect x="${x}" y="8" width="84" height="136" rx="12" fill="#0f0f0f" stroke="#fff" stroke-width="2"/>`;
  s += `<rect x="${x + 8}" y="20" width="68" height="4" rx="2" fill="#2a2a2a"/><rect class="tut-qtimer" x="${x + 8}" y="20" width="68" height="4" rx="2" fill="#fff"/>`;
  s += `<rect x="${x + 8}" y="32" width="64" height="6" rx="3" fill="#8a8a8a"/><rect x="${x + 8}" y="43" width="44" height="6" rx="3" fill="#8a8a8a"/>`;
  for (let i = 0; i < 4; i++) {
    const y = 60 + i * 18;
    s += `<rect class="${i === pick ? 'tut-pick-' + who : ''}" x="${x + 8}" y="${y}" width="68" height="13" rx="4" fill="#161616" stroke="#3a3a3a" stroke-width="1.5"/>`;
    s += text(x + 15, y + 10, 'ABCD'[i], { size: 8, fill: '#8a8a8a' });
  }
  return s + emoji(x + 42, 134, who === 'me' ? '🙂' : '😎', 11);
}

function qzSame() {
  return svg(phone(22, 'me', 1) + phone(134, 'op', 2) + text(120, 80, '=', { size: 22, fill: '#8a8a8a' }));
}

function qzPick() {
  let s = `<rect x="40" y="8" width="160" height="134" rx="12" fill="#0f0f0f" stroke="#3a3a3a" stroke-width="2"/>`;
  s += `<rect x="52" y="20" width="136" height="7" rx="3.5" fill="#8a8a8a"/><rect x="52" y="32" width="96" height="7" rx="3.5" fill="#8a8a8a"/>`;
  for (let i = 0; i < 4; i++) {
    const y = 50 + i * 22;
    const cls = i === 1 ? 'tut-right' : i === 3 ? 'tut-dim' : '';
    s += `<rect class="${cls}" x="52" y="${y}" width="136" height="17" rx="5" fill="#161616" stroke="#3a3a3a" stroke-width="1.5"/>`;
    s += text(62, y + 12.5, 'ABCD'[i], { size: 9, fill: '#8a8a8a' });
  }
  s += emoji(176, 58.5 + 22, '🙂', 12, 'tut-late') + emoji(176, 58.5 + 66, '😎', 12, 'tut-late');
  s += emoji(150, 92, '👆', 18, 'tut-tap2');
  return svg(s);
}

function qzScore() {
  let s = text(68, 62, 'Du', { size: 11, fill: ME }) + text(172, 62, 'Gegner', { size: 11, fill: OPP });
  s += `<g class="tut-bump">${text(68, 100, '3', { size: 34, weight: 900 })}</g>`;
  s += text(120, 96, ':', { size: 26, fill: '#8a8a8a' }) + text(172, 100, '2', { size: 34, weight: 900 });
  s += text(92, 48, '+1', { size: 13, fill: '#69db7c', cls: 'tut-float' });
  const dots = ['#69db7c', '#ff6b6b', '#69db7c', '#69db7c', '#2a2a2a', '#2a2a2a', '#2a2a2a'];
  dots.forEach((c, i) => { s += `<circle cx="${84 + i * 12}" cy="128" r="4.5" fill="${c}"/>`; });
  return svg(s);
}

function qzNext() {
  return svg(`<g class="tut-press"><rect x="60" y="20" width="120" height="34" rx="10" fill="#fff"/>` +
    text(120, 42, 'WEITER', { size: 13, fill: '#000', weight: 800 }) + `</g>` +
    `<g class="tut-check1">${text(120, 80, '🙂 Du bist bereit ✓', { size: 11, fill: '#69db7c' })}</g>` +
    `<g class="tut-check2">${text(120, 100, '😎 Gegner ist bereit ✓', { size: 11, fill: '#69db7c' })}</g>` +
    `<g class="tut-check3">${text(120, 132, '→ Nächste Frage!', { size: 13 })}</g>`);
}

// ---------- Hüpf-Rennen (auf Papier) ----------
const plat = (x, y, w = 30) => `<rect x="${x - w / 2}" y="${y}" width="${w}" height="5" rx="2.5" fill="${INK}"/>`;

export function chestSvg(cx, cy, scale = 1, { open = false, icon = '❄️' } = {}) {
  const id = 'gold' + (++uid);
  const s = scale;
  return `<defs><radialGradient id="${id}"><stop offset="0%" stop-color="#ffd65a" stop-opacity="0.95"/>` +
    `<stop offset="55%" stop-color="#ffbe28" stop-opacity="0.35"/><stop offset="100%" stop-color="#ffbe28" stop-opacity="0"/></radialGradient></defs>` +
    `<g transform="translate(${cx} ${cy}) scale(${s})">` +
    `<g class="tut-bob">` +
    `<circle class="tut-glow" cx="0" cy="-2" r="30" fill="url(#${id})"/>` +
    `<rect x="-16" y="-6" width="32" height="20" rx="3" fill="${INK}"/>` +
    `<rect x="-16" y="-6" width="32" height="3" fill="${GOLD}"/>` +
    `<rect x="-3" y="-2" width="6" height="8" rx="1.5" fill="${GOLD}"/>` +
    `<g class="${open ? 'tut-lid' : ''}"><path d="M-17 -6 Q-17 -17 0 -17 Q17 -17 17 -6 Z" fill="${INK}"/>` +
    `<rect x="-17" y="-8" width="34" height="2.5" fill="${GOLD}"/></g>` +
    `</g>` +
    (open ? emoji(0, -14, icon, 18, 'tut-fly') : '') +
    `</g>`;
}

function jpSteer() {
  return svg(`<rect x="70" y="8" width="100" height="134" rx="12" fill="none" stroke="${INK}" stroke-width="2"/>` +
    `<line x1="120" y1="12" x2="120" y2="138" stroke="${INK}" stroke-width="1" stroke-dasharray="4 3" opacity="0.5"/>` +
    `<rect class="tut-press-r" x="121" y="10" width="47" height="130" rx="10" fill="${INK}" opacity="0.1"/>` +
    plat(110, 100, 40) +
    `<g class="tut-steer">${emoji(110, 88, '🙂', 18)}</g>` +
    text(140, 72, '→', { size: 16, fill: INK, cls: 'tut-arrow' }) +
    emoji(150, 124, '👆', 20, 'tut-tap3') +
    text(95, 30, 'links', { size: 9, fill: '#888' }) + text(145, 30, 'rechts', { size: 9, fill: '#888' }), { paper: true });
}

function jpUp() {
  return svg(plat(60, 128) + plat(112, 98) + plat(176, 70) + plat(104, 40) +
    `<path d="M106 98 l3 -3 l-3 -3 l3 -3 l-3 -3" stroke="${INK}" stroke-width="1.4" fill="none"/>` +
    `<g class="tut-hop">${emoji(0, 0, '🙂', 16)}</g>` +
    text(228, 60, '⟶', { size: 12, fill: '#999' }) + text(14, 60, '⟶', { size: 12, fill: '#999' }) +
    text(120, 146, 'rechts raus = links rein', { size: 8.5, fill: '#888', weight: 600 }), { paper: true });
}

function jpChest() {
  return svg(chestSvg(80, 92, 1.4) + chestSvg(170, 92, 1.4, { open: true, icon: '❄️' }) +
    text(80, 140, 'Truhe', { size: 9, fill: '#888' }) + text(170, 140, 'aufgesprungen!', { size: 9, fill: '#888' }), { paper: true });
}

function jpGoal() {
  let s = '';
  for (let i = 0; i < 12; i++) s += `<rect x="${60 + i * 10}" y="${i % 2 ? 22 : 18}" width="10" height="4" fill="${i % 2 ? INK : '#fff'}" stroke="${INK}" stroke-width="0.4"/>`;
  s += text(120, 14, 'ZIEL', { size: 9, fill: INK, weight: 900 });
  s += `<line x1="60" y1="${26}" x2="180" y2="26" stroke="${INK}" stroke-width="1"/>`;
  [120, 92, 64].forEach((y, i) => {
    s += `<line x1="60" y1="${y}" x2="180" y2="${y}" stroke="${INK}" stroke-width="1" opacity="0.6"/>` +
      `<path d="M176 ${y} V${y - 12} L168 ${y - 9} L176 ${y - 6}" fill="${INK}" stroke="${INK}" stroke-width="0.8"/>` +
      text(196, y - 4, String(3 - i), { size: 9, fill: INK, weight: 800 });
  });
  s += `<g class="tut-climb">${emoji(110, 128, '🙂', 16)}${emoji(124, 138, '🚀', 9, 'tut-boost')}</g>`;
  return svg(s, { paper: true });
}

// ---------- Nicklas sucht (Strand bei Nacht) ----------
const NIGHT = '#1b2232';
const BEAM = '#ffe68a';
const night = () => `<rect width="240" height="150" rx="10" fill="${NIGHT}"/>`;
// Strandkorb (Haube mit Streifen) und Bierkiste, wie auf der Karte
function korb(x, y, s = 22) {
  let st = '';
  for (let i = 0; i < 5; i++) st += `<rect x="${x + 2 + i * (s - 4) / 5}" y="${y + 1}" width="${(s - 4) / 5 + 0.3}" height="${s * 0.45}" fill="${i % 2 ? '#3a4562' : '#8b95ab'}"/>`;
  return `<rect x="${x + 3}" y="${y + s * 0.38}" width="${s - 6}" height="${s * 0.56}" rx="2" fill="#4b5368"/>` + st +
    `<rect x="${x + 5}" y="${y + s * 0.36}" width="${s - 10}" height="${s * 0.22}" rx="2" fill="#151a28"/>`;
}
function kiste(x, y, w = 20, hh = 20) {
  let caps = '';
  for (let i = 0; i < 3; i++) for (let j = 0; j < 2; j++) caps += `<circle cx="${x + w * (0.24 + i * 0.26)}" cy="${y + hh * (0.32 + j * 0.36)}" r="${Math.min(w, hh) * 0.08}" fill="#b8923f"/>`;
  return `<rect x="${x}" y="${y}" width="${w}" height="${hh}" rx="2" fill="#5b3a29"/>` +
    `<rect x="${x + 2}" y="${y + 2}" width="${w - 4}" height="${hh - 4}" fill="none" stroke="#2f1d14" stroke-width="1"/>` + caps;
}
// Lichtkegel von (x, y) in Richtung a (Grad), 70° breit, r lang
function cone(x, y, a, r, { fill = BEAM, cls = 'tut-beam' } = {}) {
  const p = (d) => [x + Math.cos(((a + d) * Math.PI) / 180) * r, y + Math.sin(((a + d) * Math.PI) / 180) * r];
  const [x1, y1] = p(-35), [x2, y2] = p(35);
  return `<path class="${cls}" d="M${x} ${y} L${x1.toFixed(1)} ${y1.toFixed(1)} A${r} ${r} 0 0 1 ${x2.toFixed(1)} ${y2.toFixed(1)} Z" fill="${fill}" opacity="0.55"/>`;
}
const eyes = (x, y, size = 18) => `<circle cx="${x}" cy="${y}" r="${size * 0.62}" fill="#080a12" opacity="0.8"/>` + emoji(x, y, '👀', size);
// Steuerkreuz: 4 Tasten um (cx, cy)
function dpad(cx, cy, s = 20, cls = {}) {
  const key = (dx, dy, arrow, c) => `<g class="${c || ''}"><rect x="${cx + dx - s / 2}" y="${cy + dy - s / 2}" width="${s}" height="${s}" rx="5" fill="${NIGHT}" stroke="#fff" stroke-width="1.8"/>` +
    text(cx + dx, cy + dy + s * 0.18, arrow, { size: s * 0.45 }) + `</g>`;
  const g = s + 3;
  return key(0, -g, '▲', cls.up) + key(-g, 0, '◀', cls.left) + key(g, 0, '▶', cls.right) + key(0, g, '▼', cls.down) +
    `<circle cx="${cx}" cy="${cy}" r="${s * 0.22}" fill="#2a2a2a"/>`;
}

function hdMove() {
  const T = 22, x0 = 14, y0 = 30;
  let s = night();
  for (let r = 0; r < 4; r++) for (let c = 0; c < 6; c++) {
    if ((r + c) % 2) s += `<rect x="${x0 + c * T}" y="${y0 + r * T}" width="${T}" height="${T}" fill="#1e2537"/>`;
  }
  s += `<rect x="${x0}" y="${y0}" width="${6 * T}" height="${4 * T}" fill="none" stroke="#2f3850" stroke-width="1"/>`;
  s += korb(x0 + 3 * T, y0 + T) + kiste(x0 + T + 1, y0 + 1, T - 2, T - 2) + korb(x0 + 5 * T, y0 + 3 * T);
  // Figur läuft Kästchen für Kästchen: 2 nach rechts, dann hoch (Animation in style.css: .tut-walk)
  s += `<g class="tut-walk">${emoji(x0 + T * 0.5, y0 + T * 3.5, '🙂', 16)}</g>`;
  s += dpad(190, 76, 22, { right: 'tut-key-r', up: 'tut-key-u' });
  s += text(190, 140, 'Steuerkreuz', { size: 9, fill: '#8a8a8a', weight: 600 });
  s += text(80, 140, 'Kästchen für Kästchen', { size: 9, fill: '#8a8a8a', weight: 600 });
  return svg(s);
}

function hdCone() {
  const N = [34, 78];
  let s = night();
  s += cone(N[0], N[1], 0, 175);
  // Schatten hinter der Bierkiste: dort kommt das Licht nicht hin
  s += `<path d="M120 63 L240 45 L240 94 L120 85 Z" fill="${NIGHT}"/>`;
  s += kiste(118, 63, 22, 22);
  s += eyes(N[0], N[1], 18);
  s += emoji(178, 70, '🙂', 17) + text(178, 96, 'sicher ✓', { size: 10, fill: '#69db7c' });
  s += `<g class="tut-caught"><circle cx="150" cy="116" r="11" fill="none" stroke="#ff4b4b" stroke-width="2.5"/></g>`;
  s += emoji(150, 116, '😱', 15) + text(150, 140, 'entdeckt!', { size: 10, fill: '#ff6b6b' });
  s += text(36, 22, 'Nicklas', { size: 10, fill: '#fff' });
  return svg(s);
}

function hdChest() {
  let s = night();
  s += chestSvg(62, 84, 1.5, { open: true, icon: '👻' });
  s += text(176, 44, 'Für dich: 👟 👻', { size: 11 });
  s += text(176, 78, 'Gegen deinen Gegner:', { size: 10, fill: '#cfd3dc', weight: 600 });
  s += text(176, 94, '🧊 🔀 🌫️', { size: 13 });
  s += text(176, 126, 'Für beide: 🔦', { size: 11 });
  return svg(s);
}

function hdLast() {
  const N = [200, 52];
  let s = night();
  s += cone(N[0], N[1], 180, 120, { fill: '#ff5a50', cls: 'tut-redflash' });
  s += eyes(N[0], N[1], 18);
  s += `<g class="tut-caught"><circle cx="112" cy="52" r="12" fill="none" stroke="#ff4b4b" stroke-width="2.5"/></g>`;
  s += emoji(112, 52, '😎', 16);
  s += `<g class="tut-pop"><rect x="80" y="20" width="64" height="15" rx="7" fill="#c81414"/>` + text(112, 31, 'ENTDECKT!', { size: 9, weight: 900 }) + `</g>`;
  s += kiste(34, 30, 24, 24) + emoji(46, 72, '🙂', 16) + text(46, 96, '🏆 Sieg', { size: 10, fill: '#69db7c' });
  // Zeitleiste: ab 0:20 wird Nicklas immer schneller (die Leiste wird immer gelber), nach 3:00 unentschieden
  // (eigene id je Bild: das Bild kann mehrmals auf der Seite stehen)
  const gid = 'tut-hd-ramp' + (++uid);
  s += `<defs><linearGradient id="${gid}" x1="0" x2="1"><stop offset="0" stop-color="#8a8a8a"/>`
    + '<stop offset="1" stop-color="#ffd43b"/></linearGradient></defs>';
  s += `<rect x="24" y="112" width="192" height="6" rx="3" fill="#2a2a2a"/><rect x="24" y="112" width="24" height="6" rx="3" fill="#8a8a8a"/>`;
  s += `<rect x="45" y="112" width="171" height="6" rx="3" fill="url(#${gid})"/>`;
  s += text(24, 132, '0:00', { size: 8.5, fill: '#8a8a8a', anchor: 'start', weight: 600 });
  s += text(118, 132, '⚡ ab 0:20 schneller', { size: 8.5, fill: '#ffd43b', weight: 600 });
  s += text(216, 132, '3:00 🤝', { size: 8.5, fill: '#8a8a8a', anchor: 'end', weight: 600 });
  return svg(s);
}

export const ART = { c4Drop, c4Turns, c4Four, c4Full, bsPlace, bsShoot, bsHit, bsSunk, qzSame, qzPick, qzScore, qzNext, jpSteer, jpUp, jpChest, jpGoal,
  hdMove, hdCone, hdChest, hdLast };
