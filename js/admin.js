// Admin: Season starten/ändern, Ankündigung, Shop verwalten, Spieler (PIN neu, löschen).
// Alles, was sich nicht rückgängig machen lässt, braucht „Bist du sicher?“ + die Admin-PIN.
import { SEASON_COLORS } from './config.js';
import { h, modal, toast, nameTag, errorText, lastDay } from './ui.js';
import {
  S, sb, rpc, loadSeasons, loadShop, loadPlayers, loadAnnouncement, livePlayers, seasonByNum, tierOf,
} from './core.js';
import { renderMain, isSingleEmoji, refreshStatus, markAnnouncementSeen } from './app.js';

const SEASON_EMOJIS = 3; // so viele Season-Emojis gibt es beim Start

export async function renderAdmin(el) {
  if (!S.isAdmin) {
    el.append(h('p', { class: 'muted' }, 'Diese Seite ist nur für den Admin.'));
    return;
  }
  el.append(h('h2', {}, '🛠️ Admin'));
  const box = h('div', {}, h('p', { class: 'muted' }, 'Lade…'));
  el.append(box);
  let owners = new Map();
  try {
    await Promise.all([loadSeasons(), loadShop(), loadPlayers(), loadAnnouncement()]);
    const { data } = await sb.from('owned_emojis').select('item_id');
    for (const o of data || []) owners.set(o.item_id, (owners.get(o.item_id) || 0) + 1);
  } catch (e) {
    box.innerHTML = '';
    box.append(h('p', { class: 'error' }, errorText(e)));
    return;
  }
  if (!el.isConnected) return;
  box.innerHTML = '';
  box.append(seasonSection(), announceSection(), shopSection(owners), playersSection());
}

const rerender = () => { if (!S.inMatch && !S.practice) renderMain(); };

// Abfrage „Bist du sicher?“ mit Admin-PIN. action(pin) macht die eigentliche Arbeit.
function confirmWithPin({ title, lines = [], ok = 'Ja, machen', action }) {
  const pin = h('input', { class: 'input pin-input', type: 'password', inputmode: 'numeric', maxlength: 4, placeholder: '••••', autocomplete: 'off' });
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn danger' }, ok);
  const close = modal(h('div', { class: 'form' },
    h('h3', { class: 'center' }, title),
    lines.map((l) => h('p', { class: 'small' }, l)),
    h('label', {}, 'Bist du sicher? Dann deine Admin-PIN:'), pin, err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn)));
  btn.addEventListener('click', async () => {
    err.textContent = '';
    if (!/^\d{4}$/.test(pin.value)) { err.textContent = 'Bitte deine 4-stellige PIN eingeben.'; return; }
    btn.disabled = true;
    try {
      await action(pin.value);
      close();
    } catch (e) {
      err.textContent = errorText(e);
      pin.value = '';
      btn.disabled = false;
    }
  });
  setTimeout(() => pin.focus(), 50);
}

function section(title, ...children) {
  return h('section', { class: 'admin-sec' }, h('h3', {}, title), ...children);
}

function colorPicker(value, onChange) {
  let cur = value;
  const row = h('div', { class: 'season-colors' });
  const draw = () => {
    row.innerHTML = '';
    for (const [label, c] of SEASON_COLORS) {
      row.append(h('button', {
        type: 'button', class: 'swatch' + (cur && cur.toUpperCase() === c.toUpperCase() ? ' sel' : ''),
        style: { background: c }, title: label, 'aria-label': label,
        onclick: () => { cur = c; draw(); onChange(c); },
      }));
    }
  };
  draw();
  return row;
}

// Heute (Berlin) als JJJJ-MM-TT, plus n Tage
function berlinDay(plus = 0) {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Berlin' }).format(new Date(Date.now() + S.timeOffset));
  const d = new Date(today + 'T12:00:00Z');
  d.setUTCDate(d.getUTCDate() + plus);
  return d.toISOString().slice(0, 10);
}

// ---------------------------------------------------------------------
// Season
// ---------------------------------------------------------------------
function seasonSection() {
  const cur = seasonByNum(S.seasonNum);
  if (cur && cur.num >= 1) return seasonEdit(cur);
  return seasonStart();
}

function seasonEdit(s) {
  const name = h('input', { class: 'input', maxlength: 30, value: s.name });
  const motto = h('input', { class: 'input', maxlength: 80, value: s.motto || '', placeholder: 'Motto (optional)' });
  let color = s.color || SEASON_COLORS[0][1];
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, 'Speichern');
  const prize = S.items.find((i) => i.id === s.prize_item);
  btn.addEventListener('click', async () => {
    err.textContent = '';
    btn.disabled = true;
    try {
      await rpc('admin_update_season', { p_token: S.token, p_name: name.value.trim(), p_motto: motto.value.trim(), p_color: color });
      await loadSeasons();
      toast('Season gespeichert ✓');
      rerender();
    } catch (e) { err.textContent = errorText(e); }
    btn.disabled = false;
  });
  return section(`🏁 Season ${s.num} läuft`,
    h('div', { class: 'form' },
      h('label', {}, 'Name'), name,
      h('label', {}, 'Motto'), motto,
      h('label', {}, 'Farbe'), colorPicker(color, (c) => { color = c; }),
      h('p', { class: 'small' }, `Endet am ${lastDay(s.ends_at)} um Mitternacht. Das Enddatum lässt sich nicht mehr ändern.`),
      prize ? h('p', { class: 'small' }, 'Sieger-Emoji: ', h('span', { class: 'prize-emoji' }, prize.emoji)) : null,
      h('p', { class: 'hint' }, 'Season-Emojis verwaltest du unten im Shop. Eine neue Season kannst du starten, wenn diese vorbei ist.'),
      err, btn));
}

function seasonStart() {
  const next = Math.max(0, ...S.seasons.map((s) => s.num)) + 1;
  const name = h('input', { class: 'input', maxlength: 30, placeholder: 'z. B. Winter-Cup' });
  const motto = h('input', { class: 'input', maxlength: 80, placeholder: 'Motto (optional)' });
  let color = null;
  const end = h('input', { class: 'input', type: 'date', min: berlinDay(1), max: berlinDay(400) });
  const rows = [];
  for (let i = 0; i < SEASON_EMOJIS; i++) {
    rows.push({
      emoji: h('input', { class: 'input emoji-input small-emoji', maxlength: 16, placeholder: '🙂', autocomplete: 'off' }),
      price: h('input', { class: 'input price-input', type: 'number', min: 1, max: 99, inputmode: 'numeric', placeholder: 'Preis' }),
    });
  }
  const prize = h('input', { class: 'input emoji-input small-emoji', maxlength: 16, placeholder: '🏆', autocomplete: 'off' });
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, `Season ${next} starten`);
  const running = seasonByNum(S.seasonNum);

  btn.addEventListener('click', () => {
    err.textContent = '';
    const n = name.value.trim();
    const items = rows.map((r) => ({ emoji: r.emoji.value.trim(), price: Number(r.price.value) }));
    const all = [...items.map((i) => i.emoji), prize.value.trim()];
    if (n.length < 2) return (err.textContent = 'Bitte einen Namen eingeben (2 bis 30 Zeichen).');
    if (!color) return (err.textContent = 'Bitte eine Farbe wählen.');
    if (!end.value) return (err.textContent = 'Bitte den letzten Tag der Season wählen.');
    if (end.value < berlinDay(1)) return (err.textContent = 'Der letzte Tag muss in der Zukunft liegen.');
    if (items.some((i) => !isSingleEmoji(i.emoji))) return (err.textContent = `Bitte ${SEASON_EMOJIS} Season-Emojis eingeben (je genau eins).`);
    if (items.some((i) => !(i.price >= 1 && i.price <= 99 && Number.isInteger(i.price)))) return (err.textContent = 'Jedes Season-Emoji braucht einen Preis von 1 bis 99 Bier.');
    if (!isSingleEmoji(prize.value)) return (err.textContent = 'Bitte ein Sieger-Emoji eingeben.');
    if (new Set(all).size !== all.length) return (err.textContent = 'Jedes Emoji darf nur einmal vorkommen.');
    const lines = [
      `Season ${next} „${n}“ läuft bis ${end.value.split('-').reverse().join('.')} (Mitternacht). Das Enddatum lässt sich danach nicht mehr ändern.`,
      `Season-Emojis: ${items.map((i) => `${i.emoji} ${i.price} Bier`).join(' · ')} – Sieger-Emoji: ${prize.value.trim()}`,
    ];
    if (next === 1) lines.push('Achtung: Die Beta endet. Alle fangen bei 0 an – Season-Tabelle, ewige Tabelle und Bier (jeder bekommt 3 Bier Startgeschenk). Gekaufte Emojis bleiben.');
    confirmWithPin({
      title: `Season ${next} starten?`, lines, ok: 'Season starten',
      action: async (pin) => {
        await rpc('admin_start_season', {
          p_token: S.token, p_pin: pin, p_name: n, p_motto: motto.value.trim(), p_color: color,
          p_end: end.value, p_prize: prize.value.trim(), p_items: items,
        });
        toast(`Season ${next} läuft! 🏁`);
        await loadShop().catch(() => {});
        await refreshStatus();
        rerender();
      },
    });
  });

  return section(`🏁 Season ${next} starten`,
    h('div', { class: 'form' },
      running && running.num === 0
        ? h('p', { class: 'small' }, 'Gerade läuft die Beta (Season 0).')
        : h('p', { class: 'small' }, 'Gerade läuft keine Season. Spiele zählen nur für die ewige Tabelle und fürs Bier.'),
      h('label', {}, 'Name'), name,
      h('label', {}, 'Motto'), motto,
      h('label', {}, 'Farbe'), colorPicker(null, (c) => { color = c; }),
      h('label', {}, 'Letzter Tag'), end,
      h('p', { class: 'hint' }, 'Die Season endet um Mitternacht nach diesem Tag. Dann gibt es die Siegerehrung.'),
      h('label', {}, `Season-Emojis (nur in dieser Season zu kaufen)`),
      rows.map((r) => h('div', { class: 'item-row' }, r.emoji, r.price, h('span', { class: 'muted small' }, 'Bier'))),
      h('label', {}, 'Sieger-Emoji (bekommt nur Platz 1)'), prize,
      next === 1 ? h('div', { class: 'notice' },
        h('p', {}, 'Mit Season 1 endet die Beta: Alle fangen bei 0 an – auch in der ewigen Tabelle und beim Bier (3 Bier Startgeschenk). Gekaufte Emojis bleiben. Der Beta-Endstand kommt ins Archiv.')) : null,
      err, btn));
}

// ---------------------------------------------------------------------
// Ankündigung
// ---------------------------------------------------------------------
function announceSection() {
  const a = S.announcement;
  const text = h('textarea', { class: 'input', maxlength: 300, rows: 3, placeholder: 'Text für alle in der Lobby' });
  text.value = a ? a.text : '';
  const err = h('p', { class: 'error' });
  const send = async (value) => {
    err.textContent = '';
    try {
      const r = await rpc('admin_announce', { p_token: S.token, p_text: value });
      if (r && r.id) markAnnouncementSeen(r.id);   // die eigene Ankündigung nicht noch mal aufspringen lassen
      await loadAnnouncement();
      toast(value ? 'Ankündigung ist online 📣' : 'Ankündigung gelöscht');
      rerender();
    } catch (e) { err.textContent = errorText(e); }
  };
  return section('📣 Ankündigung',
    h('p', { class: 'small' }, a ? 'Steht gerade in der Lobby. Jeder kann sie für sich mit ✕ schließen; eine neue erscheint wieder bei allen.' : 'Gerade gibt es keine Ankündigung.'),
    h('p', { class: 'hint' }, 'Eine neue Ankündigung springt bei allen einmal groß auf (wer gerade spielt: nach dem Spiel) und steht danach oben in der Lobby.'),
    text, err,
    h('div', { class: 'btn-row' },
      a ? h('button', { class: 'btn ghost', onclick: () => send('') }, 'Löschen') : null,
      h('button', { class: 'btn', onclick: () => { if (text.value.trim()) send(text.value.trim()); else err.textContent = 'Bitte einen Text eingeben.'; } }, a ? 'Neu veröffentlichen' : 'Veröffentlichen')));
}

// ---------------------------------------------------------------------
// Shop verwalten: jedes Emoji lässt sich ändern, solange seine Season nicht abgeschlossen ist
// ---------------------------------------------------------------------
// offen = „für immer“ oder aus einer Season, die noch läuft
const openItem = (it) => it.kind === 'shop' || !!(seasonByNum(it.season) && !seasonByNum(it.season).closed_at);
const seasonText = (n) => (n === 0 ? 'nur in der Beta' : `nur in Season ${n}`);

function shopSection(owners) {
  const cur = S.seasonNum;
  const byPrice = (a, b) => a.price - b.price || a.sort - b.sort || a.id - b.id;
  const groups = [
    ['Für immer im Shop', S.items.filter((i) => i.kind === 'shop').sort(byPrice)],
    [cur === 0 ? 'Beta-Emojis (Season 0, läuft)' : `Season ${cur} (läuft)`,
      S.items.filter((i) => i.kind === 'season' && cur != null && i.season === cur && openItem(i)).sort(byPrice)],
    ['Sieger-Emoji dieser Season', S.items.filter((i) => i.kind === 'prize' && openItem(i))],
    ['Abgeschlossene Seasons (lassen sich nicht mehr ändern)',
      S.items.filter((i) => i.kind !== 'shop' && !openItem(i)).sort((a, b) => b.season - a.season || (a.kind === 'prize') - (b.kind === 'prize') || byPrice(a, b))],
  ];
  const wrap = section('🛒 Shop verwalten',
    h('p', { class: 'hint' }, 'Mit „Ändern“ stellst du Zeichen, Preis, Season und „Im Shop“ ein. Rausnehmen: keiner kann es mehr kaufen – wer es hat, behält es.'));
  for (const [title, items] of groups) {
    if (!items.length) continue;
    wrap.append(h('p', { class: 'admin-sub' }, title),
      h('ul', { class: 'list' }, items.map((it) => itemRow(it, owners.get(it.id) || 0))));
  }
  wrap.append(addItemForm());
  return wrap;
}

function itemRow(it, count) {
  const open = openItem(it);
  const sold = it.kind === 'prize' ? null : `${count}× verkauft`;
  let info;
  if (it.kind === 'prize') {
    const s = seasonByNum(it.season);
    const champ = s && s.champion ? S.players.get(s.champion) : null;
    info = [h('span', {}, `Sieger-Emoji Season ${it.season}`), champ ? h('span', {}, ' · ', nameTag(champ)) : null];
  } else {
    const where = it.kind === 'shop' ? 'für immer' : seasonText(it.season);
    info = [
      h('span', {}, `${it.price} Bier · ${where}`),
      h('span', { class: 'muted' }, [sold, it.carry && open ? 'geht mit in die nächste Season' : null, it.active ? null : 'nicht im Shop']
        .filter(Boolean).join(' · ')),
    ];
  }
  return h('li', { class: 'row admin-item' + (it.active || it.kind === 'prize' ? '' : ' inactive') },
    h('span', { class: `admin-emoji t${tierOf(it)}` }, it.emoji),
    h('span', { class: 'admin-info small' }, info),
    h('span', { class: 'spacer' }),
    open
      ? h('button', { class: 'btn ghost small', onclick: () => (it.kind === 'prize' ? editPrize(it) : editItem(it, count)) }, 'Ändern')
      : h('span', { class: 'admin-lock', title: 'abgeschlossen', 'aria-label': 'abgeschlossen' }, '🔒'));
}

// Ein Emoji ändern: Zeichen, Preis, wo es es gibt, mitnehmen, im Shop ja/nein
function editItem(it, count) {
  const cur = S.seasonNum;
  const emoji = h('input', { class: 'input emoji-input small-emoji', maxlength: 16, value: it.emoji, autocomplete: 'off' });
  const price = h('input', { class: 'input price-input', type: 'number', min: 1, max: 99, inputmode: 'numeric', value: it.price });
  // „für immer“ oder nur in der laufenden Season (eine abgeschlossene Season gibt es hier nicht)
  const seasonNum = it.kind === 'season' ? it.season : cur;
  const kind = h('select', { class: 'input kind-select' },
    h('option', { value: 'shop' }, 'Für immer'),
    seasonNum != null ? h('option', { value: 'season' }, seasonNum === 0 ? 'Nur in der Beta' : `Nur in Season ${seasonNum}`) : null);
  kind.value = it.kind;
  const carry = h('input', { type: 'checkbox' });
  carry.checked = !!it.carry;
  const active = h('input', { type: 'checkbox' });
  active.checked = !!it.active;
  const carryRow = h('div', {},
    h('label', { class: 'check-row' }, carry, ' In die nächste Season mitnehmen'),
    h('p', { class: 'hint' }, 'Dann wird es beim Start der nächsten Season nicht ausverkauft, sondern ist dort weiter als Season-Emoji zu kaufen.'));
  const ownHint = h('p', { class: 'hint warn' });
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, 'Speichern');
  const sync = () => {
    carryRow.hidden = kind.value !== 'season';
    const changed = emoji.value.trim() !== it.emoji;
    ownHint.hidden = !(changed && count > 0);
    ownHint.textContent = `Schon ${count}× gekauft: Wer es hat, behält ${it.emoji}. Im Shop gibt es ab dann das neue Zeichen.`;
  };
  emoji.addEventListener('input', sync);
  kind.addEventListener('change', sync);
  sync();

  const close = modal(h('div', { class: 'form' },
    h('h3', { class: 'center' }, 'Emoji ändern'),
    h('p', { class: 'center admin-big-emoji' }, it.emoji),
    h('label', {}, 'Zeichen'), emoji,
    h('label', {}, 'Preis'), h('div', { class: 'item-row' }, price, h('span', { class: 'muted small' }, 'Bier (1 bis 99)')),
    h('label', {}, 'Zu kaufen'), kind,
    carryRow,
    h('label', { class: 'check-row' }, active, ' Im Shop (zu kaufen)'),
    h('p', { class: 'hint' }, 'Ohne Haken kann es keiner mehr kaufen – wer es hat, behält es.'),
    ownHint, err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn)));

  btn.addEventListener('click', async () => {
    err.textContent = '';
    const e = emoji.value.trim(), p = Number(price.value);
    if (!isSingleEmoji(e)) return (err.textContent = 'Bitte genau ein Emoji eingeben.');
    if (!(p >= 1 && p <= 99 && Number.isInteger(p))) return (err.textContent = 'Der Preis muss zwischen 1 und 99 Bier liegen.');
    btn.disabled = true;
    try {
      const r = await rpc('admin_edit_item', {
        p_token: S.token, p_item: it.id, p_emoji: e, p_price: p, p_kind: kind.value,
        p_carry: kind.value === 'season' && carry.checked, p_active: active.checked,
      });
      await loadShop();
      close();
      toast(r && r.replaced ? `Gespeichert ✓ Im Shop steht jetzt ${e} – wer ${it.emoji} hat, behält es.` : 'Gespeichert ✓', 3500);
      rerender();
    } catch (x) { err.textContent = errorText(x); btn.disabled = false; }
  });
}

// Sieger-Emoji der laufenden Season: nur das Zeichen
function editPrize(it) {
  const emoji = h('input', { class: 'input emoji-input small-emoji', maxlength: 16, value: it.emoji, autocomplete: 'off' });
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, 'Speichern');
  const close = modal(h('div', { class: 'form' },
    h('h3', { class: 'center' }, 'Sieger-Emoji ändern'),
    h('p', { class: 'center admin-big-emoji' }, it.emoji),
    h('label', {}, `Zeichen (bekommt nur Platz 1 von Season ${it.season})`), emoji, err,
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn)));
  btn.addEventListener('click', async () => {
    err.textContent = '';
    const e = emoji.value.trim();
    if (!isSingleEmoji(e)) return (err.textContent = 'Bitte genau ein Emoji eingeben.');
    btn.disabled = true;
    try {
      await rpc('admin_edit_item', { p_token: S.token, p_item: it.id, p_emoji: e, p_price: null, p_kind: null, p_carry: null, p_active: null });
      await Promise.all([loadShop(), loadSeasons()]);
      close();
      toast('Gespeichert ✓');
      rerender();
    } catch (x) { err.textContent = errorText(x); btn.disabled = false; }
  });
}

function addItemForm() {
  const emoji = h('input', { class: 'input emoji-input small-emoji', maxlength: 16, placeholder: '🙂', autocomplete: 'off' });
  const price = h('input', { class: 'input price-input', type: 'number', min: 1, max: 99, inputmode: 'numeric', placeholder: 'Preis' });
  const hasSeason = S.seasonNum != null;
  const kind = h('select', { class: 'input kind-select' },
    h('option', { value: 'shop' }, 'Für immer'),
    hasSeason ? h('option', { value: 'season' }, S.seasonNum === 0 ? 'Nur in der Beta' : `Nur Season ${S.seasonNum}`) : null);
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn small' }, 'Hinzufügen');
  btn.addEventListener('click', async () => {
    err.textContent = '';
    const e = emoji.value.trim(), p = Number(price.value);
    if (!isSingleEmoji(e)) return (err.textContent = 'Bitte genau ein Emoji eingeben.');
    if (!(p >= 1 && p <= 99 && Number.isInteger(p))) return (err.textContent = 'Der Preis muss zwischen 1 und 99 liegen.');
    btn.disabled = true;
    try {
      await rpc('admin_add_item', { p_token: S.token, p_emoji: e, p_price: p, p_kind: kind.value });
      await loadShop();
      toast(`${e} ist im Shop ✓`);
      rerender();
    } catch (x) { err.textContent = errorText(x); btn.disabled = false; }
  });
  return h('div', { class: 'add-item' },
    h('p', { class: 'admin-sub' }, 'Neues Emoji'),
    h('div', { class: 'item-row' }, emoji, price, kind, btn),
    h('p', { class: 'hint' }, 'Je teurer, desto größer im Spiel: 1–2 klein, 3–4 mittel, 5–9 groß mit Regen, ab 10 riesig mit viel Regen.'),
    err);
}

// ---------------------------------------------------------------------
// Spieler
// ---------------------------------------------------------------------
function playersSection() {
  const list = livePlayers().filter((p) => p.id !== S.me.id).sort((a, b) => a.name.localeCompare(b.name));
  return section('👥 Spieler',
    list.length ? h('ul', { class: 'list' }, list.map((p) => h('li', { class: 'row' },
      nameTag(p), h('span', { class: 'spacer' }),
      h('button', { class: 'btn ghost small', onclick: () => resetPin(p) }, 'PIN neu'),
      h('button', { class: 'btn ghost small danger-text', onclick: () => deletePlayer(p) }, 'Löschen'))))
      : h('p', { class: 'muted' }, 'Noch keine anderen Spieler.'),
    h('p', { class: 'hint' }, 'Deine eigene PIN änderst du oben im Menü unter „PIN ändern“.'));
}

function resetPin(p) {
  const pin = h('input', { class: 'input pin-input', type: 'text', inputmode: 'numeric', maxlength: 4, placeholder: '1234', autocomplete: 'off' });
  const err = h('p', { class: 'error' });
  const btn = h('button', { class: 'btn' }, 'Speichern');
  const close = modal(h('div', { class: 'form' },
    h('h3', { class: 'center' }, 'Neue PIN für ', nameTag(p)),
    h('label', {}, 'Neue PIN (4 Ziffern)'), pin, err,
    h('p', { class: 'hint' }, 'Sag sie danach weiter. Unter „PIN ändern“ lässt sie sich jederzeit selbst ändern.'),
    h('div', { class: 'btn-row' }, h('button', { class: 'btn ghost', onclick: () => close() }, 'Abbrechen'), btn)));
  btn.addEventListener('click', async () => {
    err.textContent = '';
    if (!/^\d{4}$/.test(pin.value)) { err.textContent = 'Die PIN muss aus 4 Ziffern bestehen.'; return; }
    btn.disabled = true;
    try {
      await rpc('admin_reset_pin', { p_token: S.token, p_player: p.id, p_new: pin.value });
      close();
      toast(`Neue PIN für ${p.name} ist gesetzt ✓`);
    } catch (e) { err.textContent = errorText(e); btn.disabled = false; }
  });
  setTimeout(() => pin.focus(), 50);
}

function deletePlayer(p) {
  confirmWithPin({
    title: `${p.emoji} ${p.name} löschen?`,
    lines: [
      'Das lässt sich nicht rückgängig machen.',
      'Gespielte Spiele bleiben – dort steht dann „Ehemaliger Spieler“. Name, Emoji und Farbe werden wieder frei. Gekaufte Emojis und Bier sind weg.',
    ],
    ok: 'Endgültig löschen',
    action: async (pin) => {
      await rpc('admin_delete_player', { p_token: S.token, p_pin: pin, p_player: p.id });
      await loadPlayers();
      toast(`${p.name} wurde gelöscht.`);
      rerender();
    },
  });
}
