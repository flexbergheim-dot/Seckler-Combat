// Gemeinsamer Rahmen für alle Live-Spiele: Spielerköpfe, Status, Timer,
// "Gegner ist weg", Ergebnis, Revanche, Emojis, Herzschlag, Live-Updates, Zurück-Taste.
// Das eigentliche Spiel steckt in einer "Ansicht" (z. B. connect4.js, battleship.js, quiz.js, jump.js, hide.js).
import { S, sb, rpc, loadPlayers, loadShop, loadStatus } from './core.js';
import { sendChallenge } from './app.js';
import { h, toast, nameTag, errorText, ts, beerAmount } from './ui.js';
import { TURN_SECONDS, AWAY_SECONDS, GAMES, REACTIONS } from './config.js';
import { showReaction, emojiTray, emojiRow, showBottle, showSixpack } from './emojis.js';
import { RULES, COMMON_RECORDS, SIXPACK_WHY } from './rules-data.js';
import * as connect4 from './connect4.js';
import * as battleship from './battleship.js';
import * as quiz from './quiz.js';
import * as jump from './jump.js';
import * as hide from './hide.js';

const VIEWS = { connect4, battleship, quiz, jump, hide };

// Öffnet ein Spiel. Gibt { destroy } zurück.
export function openGame(root, matchId, { onExit, onFinished }) {
  let m = null;
  let view = null;
  let closed = false;
  let headDone = false;
  let triedPlayers = false;
  let resultShown = false;
  let fails = 0;
  let beat = null;
  let ui = null;
  // Emojis
  const seenRx = new Set();
  let rxMax = 0;
  const used = { game: 0, result: 0 };
  let usedLoaded = false;
  let tray = null;
  let rxPoll = null;
  let bottleShown = false;   // Pop-up „… hat die Bierflasche …“ schon gezeigt

  root.innerHTML = '';
  const head = h('div', { class: 'match-head' });
  const tag = h('div', { class: 'match-tag' });
  const status = h('div', { class: 'match-status' }, 'Lade Spiel…');
  const timerBar = h('div', { class: 'timer', hidden: true }, h('div', { class: 'timer-fill' }));
  const away = h('div', { class: 'away', hidden: true });
  const conn = h('div', { class: 'away', hidden: true }, 'Keine Verbindung… versuche es weiter.');
  const area = h('div', { class: 'game-area' });
  const surrenderBtn = h('button', { class: 'btn ghost small', onclick: surrender, hidden: true }, 'Aufgeben');
  const overlay = h('div', { class: 'result-overlay', hidden: true });
  const foot = h('div', { class: 'match-foot' }, surrenderBtn);

  const screen = h('div', { class: 'screen match' }, head, tag, status, timerBar, away, conn, area, foot, overlay);
  root.append(screen);

  const serverNow = () => Date.now() + S.timeOffset;
  const meIs1 = () => m.p1 === S.me.id;
  const oppId = () => (meIs1() ? m.p2 : m.p1);
  const playerOf = (id) => S.players.get(id);

  // Werkzeugkasten für die Spiel-Ansichten
  const ctx = {
    area,
    serverNow,
    playerOf,
    get me() { return S.me; },
    get match() { return m; },
    get opponent() { return m ? playerOf(oppId()) : null; },
    // Server-Funktion aufrufen, ohne das Ergebnis anzuwenden
    rpc: (name, args = {}) => rpc(name, { p_token: S.token, p_match: matchId, ...args }),
    // Spielzug schicken: Ergebnis wird sofort angezeigt, Fehler als Hinweis
    async call(name, args = {}) {
      try {
        const res = await rpc(name, { p_token: S.token, p_match: matchId, ...args });
        apply(res.match, res.now);
        if (res.error) toast(errorText(res.error));
        return res;
      } catch (e) {
        toast(errorText(e));
        refresh();
        return null;
      }
    },
    // fertige Server-Antwort anzeigen (ohne Fehler-Hinweis)
    apply: (row, now) => apply(row, now),
    rerender: () => { if (!closed && m && view) render(m); },
    // sofort beim Server nachfragen (z. B. wenn eine Frist abgelaufen ist)
    refresh: () => refresh(),
    // Bierflasche wurde geschnappt (by: 1 oder 2) – für Ansichten, die es vor dem Server wissen (Hüpf-Rennen)
    showBottle: (by) => popBottle(by),
  };

  function apply(row, now) {
    if (closed || !row) return;
    if (now) { const t = ts(now); if (!Number.isNaN(t)) S.timeOffset = t - Date.now(); }
    if (m) {
      // Veraltete Live-Meldungen ignorieren (können nach einer neueren Antwort ankommen)
      if (m.status !== 'active' && row.status === 'active') return;
      if (!row.state || typeof row.state !== 'object') row = { ...row, state: m.state };
      if (view && view.isStale && view.isStale(m, row)) return;
    }
    if (!row.state || typeof row.state !== 'object') return;
    const prev = m;
    m = row;
    if (!view) {
      const mod = VIEWS[m.game];
      if (!mod) { status.textContent = 'Dieses Spiel kennt die App noch nicht. Bitte neu laden.'; return; }
      view = mod.createView(ctx);
      setupEmojis();
    }
    render(prev);
  }

  function render(prev) {
    const p1 = playerOf(m.p1), p2 = playerOf(m.p2);
    if ((!p1 || !p2) && !triedPlayers) {
      triedPlayers = true;
      loadPlayers().then(() => { headDone = false; if (!closed && m) render(m); }).catch(() => {});
    }
    screen.style.setProperty('--c1', p1 ? p1.color : '#fff');
    screen.style.setProperty('--c2', p2 ? p2.color : '#888');

    if (!headDone) {
      head.innerHTML = '';
      const side = (p, n) => h('div', { class: 'side' }, view.marker ? view.marker(n) : null, nameTag(p));
      head.append(side(p1, 1), h('span', { class: 'vs' }, 'VS'), side(p2, 2));
      const g = GAMES.find((x) => x.id === m.game);
      tag.textContent = `${g ? g.name + ' · ' : ''}${m.ranked ? 'Wertungsspiel' : 'Freundschaftsspiel – zählt nicht'}`;
      tag.className = 'match-tag ' + (m.ranked ? '' : 'friendly');
      headDone = !!(p1 && p2);
    }

    view.render(m, prev);
    checkBottle(prev);

    if (m.status === 'active') {
      status.innerHTML = '';
      status.append(view.status(m));
      surrenderBtn.hidden = false;
    } else {
      status.textContent = m.status === 'abandoned' ? 'Spiel abgebrochen' : 'Spiel vorbei';
      timerBar.hidden = true;
      away.hidden = true;
      conn.hidden = true;
      if (beat) { clearInterval(beat); beat = null; }
      if (tray) { tray.close(); tray.el.hidden = true; }
      showResult();
      surrenderBtn.hidden = !view.reviewable;
    }
    tick();
  }

  // ---------- Emojis ----------
  const compact = () => !!(m && (m.game === 'jump' || m.game === 'hide') && m.status === 'active');

  // ---------- Bierflasche ----------
  // state.bottle.by: 1 oder 2 = Spieler 1 oder 2 hat sie (im Quiz 0 = keiner)
  const gotBy = (b) => !!b && (b.by === 1 || b.by === 2);
  function checkBottle(prev) {
    const b = m.state && m.state.bottle;
    if (bottleShown || !gotBy(b)) return;
    // schon vor dem Öffnen geholt (z. B. nach dem Neuladen): kein Pop-up mehr
    if (!prev || prev === m || gotBy(prev.state && prev.state.bottle)) { bottleShown = true; return; }
    popBottle(b.by);
  }
  function popBottle(by) {
    if (bottleShown || closed || !m) return;
    bottleShown = true;
    const id = by === 1 ? m.p1 : m.p2;
    const delay = (view && view.bottleDelay && view.bottleDelay(m)) || 0;
    setTimeout(() => {
      if (!closed) showBottle({ who: playerOf(id), mine: id === S.me.id, verb: m.game === 'battleship' ? 'getroffen' : 'eingesammelt', compact: compact() });
    }, delay);
  }

  function onReaction(r) {
    if (closed || !r || r.id == null || seenRx.has(r.id)) return;
    seenRx.add(r.id);
    rxMax = Math.max(rxMax, Number(r.id) || 0);
    if (r.player_id === S.me.id) return; // eigene erscheinen schon beim Abschicken
    const age = serverNow() - ts(r.created_at);
    if (age > 8000) return; // zu alt (z. B. nach dem Neuladen)
    showReaction({ emoji: r.emoji, tier: r.tier, from: playerOf(r.player_id), compact: compact() });
  }

  async function setupEmojis() {
    try {
      const [{ data }] = await Promise.all([
        sb.from('reactions').select('id,player_id,phase').eq('match_id', matchId),
        S.owned.length ? null : loadShop().catch(() => {}),
      ]);
      for (const r of data || []) {
        seenRx.add(r.id);
        rxMax = Math.max(rxMax, Number(r.id) || 0);
        if (r.player_id === S.me.id && used[r.phase] != null) used[r.phase] += 1;
      }
    } catch (e) { /* ohne Zählerstand weiter */ }
    usedLoaded = true;
    if (closed || !m || m.status !== 'active' || !S.owned.length) return;
    tray = emojiTray({ items: S.owned, left: REACTIONS.game - used.game, onSend: (it) => sendReaction(it) });
    foot.prepend(tray.el);
  }

  async function sendReaction(item, onDone) {
    try {
      const res = await rpc('send_reaction', { p_token: S.token, p_match: matchId, p_item: item.id });
      const r = res.reaction;
      if (r) {
        seenRx.add(r.id);
        rxMax = Math.max(rxMax, Number(r.id) || 0);
        used[r.phase] = (used[r.phase] || 0) + 1;
        showReaction({ emoji: r.emoji, tier: r.tier, from: S.me, compact: compact() });
        if (r.phase === 'game' && tray) tray.setLeft(res.left);
      }
      onDone && onDone(true);
    } catch (e) {
      toast(errorText(e));
      if (/no_reactions_left/.test(e.message) && tray && m && m.status === 'active') tray.setLeft(0);
      onDone && onDone(/no_reactions_left|too_late/.test(e.message));
    }
  }

  // Nach dem Spiel kommt kein Herzschlag mehr: Emojis vom Ergebnis-Bildschirm kurz selbst abholen
  function pollResultReactions() {
    if (rxPoll) return;
    const until = Date.now() + 2 * 60 * 1000;
    rxPoll = setInterval(async () => {
      if (closed || Date.now() > until || document.hidden) {
        if (closed || Date.now() > until) { clearInterval(rxPoll); rxPoll = null; }
        return;
      }
      try {
        const { data } = await sb.from('reactions').select('*').eq('match_id', matchId).gt('id', rxMax).order('id');
        for (const r of data || []) onReaction(r);
      } catch (e) { /* nächster Versuch */ }
    }, 3000);
  }

  function tick() {
    if (closed || !m || m.status !== 'active') return;
    const deadline = ts(m.turn_deadline);
    if (!Number.isNaN(deadline) && (!view.showTimer || view.showTimer(m))) {
      const total = (view.timerTotal && view.timerTotal(m)) || TURN_SECONDS;
      const left = Math.max(0, (deadline - serverNow()) / 1000);
      timerBar.hidden = false;
      const fill = timerBar.firstChild;
      fill.style.width = `${Math.min(100, (left / total) * 100)}%`;
      fill.classList.toggle('low', left < 6);
    } else timerBar.hidden = true;
    if (view.tick) view.tick(m);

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
      for (const r of Array.isArray(res.reactions) ? res.reactions : []) onReaction(r);
    } catch (e) {
      if (/unknown_match|not_logged_in/.test(e.message)) { toast(errorText(e)); exit(); return; }
      fails += 1;
      if (fails >= 2 && m && m.status === 'active') conn.hidden = false;
    }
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
    const game = m.game;
    const close = () => { overlay.hidden = true; };
    const gains = h('div', { class: 'token-gain', hidden: true });
    const emo = h('div', { class: 'result-emo', hidden: true });
    const info = view.resultInfo ? view.resultInfo(m) : null;
    overlay.innerHTML = '';
    overlay.className = 'result-overlay ' + cls;
    overlay.append(h('div', { class: 'result-box' },
      h('h2', { class: title.length > 6 ? 'long' : null }, title),
      reasons[m.end_reason] ? h('p', {}, reasons[m.end_reason]) : null,
      h('p', { class: 'pts' }, text),
      info ? h('p', { class: 'muted' }, info) : null,
      gains, emo,
      h('div', { class: 'btn-row' },
        h('button', { class: 'btn ghost', onclick: () => exit() }, 'Zur Lobby'),
        opp ? h('button', { class: 'btn', onclick: () => { exit(); sendChallenge(opp, game); } }, 'Revanche') : null),
      view.reviewable ? h('button', { class: 'link', onclick: close }, view.reviewLabel || 'Spielfeld ansehen') : null));
    const delay = (view.resultDelay && view.resultDelay(m)) ?? 300;
    setTimeout(() => { if (!closed) overlay.hidden = false; }, delay);
    showGains(gains);
    showSixpacks(delay);
    resultEmojis(emo);
    pollResultReactions();
    // nach "Spielfeld ansehen" / "Fragen ansehen" kommt man über diesen Knopf zurück zum Ergebnis
    if (view.reviewable) {
      surrenderBtn.removeEventListener('click', surrender);
      surrenderBtn.textContent = 'Ergebnis zeigen';
      surrenderBtn.addEventListener('click', () => { overlay.hidden = false; });
    }
  }

  // Bier, das dieses Spiel gebracht hat: Bierflasche, Boni, Rekorde und die Meilensteine (5 Siege, 3 am Stück, 10 Niederlagen).
  // Alle Einträge im Bier-Verlauf zu diesem Spiel haben ref 'match:<id>' (Rekorde: 'match:<id>:fast' usw.).
  async function showGains(box) {
    if (m.status !== 'finished') return;
    try {
      const { data } = await sb.from('token_ledger').select('id,amount,kind,ref').eq('player_id', S.me.id)
        .like('ref', `match:${m.id}%`).order('id');
      if (closed || !data || !data.length) return;
      const label = {
        bottle: 'Bierflasche', six: `🍻 Sixpack: ${SIXPACK_WHY[m.game] || 'überkrasse Leistung'}`,
        quiz4: '🧠 Mindestens 4 Fragen richtig', quiz7: '🧠 Alle 7 Fragen richtig',
        onesunk: '🚢 Nur 1 Schiff verloren', clean: '🚢 Weiße Weste', blitz: '🔴 Blitzsieg',
        nofall: '🦘 Ohne Absturz', marathon: '🏃 Marathon', king: '👑 Königsmörder',
        wins: 'Siege-Bonus (alle 5 Siege)', streak: 'Serien-Bonus (Siege am Stück) 🔥', losses: 'Trostpreis (alle 10 Niederlagen)',
      };
      const recordLabel = (ref) => {
        const kind = String(ref).split(':')[2];
        const def = { ...((RULES[m.game] && RULES[m.game].records) || {}), ...COMMON_RECORDS }[kind];
        return def ? `🏅 Neuer Rekord: ${def[0]} ${def[1]}` : '🏅 Neuer Rekord';
      };
      box.append(...data.map((r) => h('div', { class: 'gain-row' }, h('b', {}, beerAmount(r.amount, { sign: true })), ' ',
        r.kind === 'record' ? recordLabel(r.ref) : label[r.kind] || '')));
      box.hidden = false;
      loadStatus().catch(() => {});
    } catch (e) { /* egal */ }
  }

  // Sixpack (+6 Bier): groß bei beiden, kurz nachdem das Ergebnis erscheint – auch wenn es der Gegner geholt hat.
  // Die Einträge im Bier-Verlauf kann jeder lesen; nur bei einem gerade erst beendeten Spiel.
  async function showSixpacks(delay) {
    if (m.status !== 'finished' || !m.ranked) return;
    if (m.finished_at && serverNow() - ts(m.finished_at) > 120000) return;
    const t0 = Date.now();
    try {
      const { data } = await sb.from('token_ledger').select('player_id').eq('kind', 'six').like('ref', `match:${m.id}%`);
      if (closed || !data || !data.length) return;
      const got = new Set(data.map((r) => r.player_id));
      const mine = got.has(S.me.id), theirs = got.has(oppId());
      if (!mine && !theirs) return;
      setTimeout(() => {
        if (!closed) showSixpack({ mine, both: mine && theirs, who: playerOf(oppId()), why: SIXPACK_WHY[m.game] || '' });
      }, Math.max(0, delay + 700 - (Date.now() - t0)));
    } catch (e) { /* egal */ }
  }

  // Auf dem Ergebnis-Bildschirm darf jeder noch 1 Emoji schicken
  async function resultEmojis(box) {
    for (let i = 0; i < 20 && !usedLoaded && !closed; i++) await new Promise((r) => setTimeout(r, 150));
    if (closed || !S.owned.length || used.result >= REACTIONS.result) return;
    const row = emojiRow(S.owned, {
      onPick: (it) => {
        row.querySelectorAll('button').forEach((b) => { b.disabled = true; });
        sendReaction(it, (done) => {
          if (done) box.replaceChildren(h('p', { class: 'muted small' }, 'Emoji geschickt ✓'));
          else row.querySelectorAll('button').forEach((b) => { b.disabled = false; });
        });
      },
    });
    box.append(h('p', { class: 'muted small' }, 'Noch ein Emoji hinterherschicken?'), row);
    box.hidden = false;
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
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'reactions', filter: `match_id=eq.${matchId}` },
      (p) => onReaction(p.new))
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
    if (rxPoll) clearInterval(rxPoll);
    if (tray) tray.close();
    clearInterval(ui);
    document.removeEventListener('visibilitychange', onVis);
    window.removeEventListener('popstate', onPop);
    sb.removeChannel(channel);
    if (view && view.destroy) view.destroy();
  }

  function exit(fromBackButton) {
    if (closed) return;
    destroy();
    if (!fromBackButton && history.state && history.state.sc === 'match') history.back();
    onExit();
  }

  return { destroy };
}
