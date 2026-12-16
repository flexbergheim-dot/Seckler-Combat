// Quiz-Duell – Spielansicht (Rahmen, Timer usw. kommen aus match.js)
// Ablauf (vom Server gesteuert): Countdown → 7× (Frage 30 s → Auflösung 8 s) → Ergebnis.
// Haben beide geantwortet, bleibt die Frage stehen (die Zeit läuft weiter) und es gibt „Weiter“.
// Countdown, Frage und Auflösung lassen sich so abkürzen: Tippen beide auf „Los!“ bzw. „Weiter“,
// geht es sofort weiter (Server-Funktion quiz_go).
import { h, nameTag, ts, beerIcon } from './ui.js';
import { foundEgg } from './eggs.js';

const CATS = {
  klo: ['🚽', 'Körper & Klo'],
  sex: ['❤️', 'Liebe & Sex'],
  peinlich: ['🙈', 'Peinlich!'],
  party: ['🍻', 'Party & Alkohol'],
  umfrage: ['📊', 'Umfragen'],
  essen: ['🍔', 'Essen & Trinken'],
  kurios: ['🤯', 'Kurioses & Rekorde'],
  tiere: ['🐾', 'Tiere'], // gibt es nicht mehr, steht aber noch in alten Spielen
};
const LETTERS = ['A', 'B', 'C', 'D'];
const SECONDS = { intro: 7, question: 30, reveal: 8 };

export function createView(ctx) {
  const root = h('div', { class: 'qz' });
  ctx.area.append(root);

  let key = null;       // was gerade aufgebaut ist: 'intro', 'q:3', 'end:7'
  let els = {};         // Elemente der aktuellen Ansicht
  let sending = false;
  let lastPoke = 0;
  const scoreEls = {};  // Punktestand neben den Namen oben
  const picks = new Map();
  const goSent = new Set(); // „Los!“/„Weiter“ schon getippt (für 'intro:-1', 'reveal:3' …)

  const meN = () => (ctx.match.p1 === ctx.me.id ? 1 : 2);
  const oppN = () => 3 - meN();
  const cat = (id) => CATS[id] || ['❓', 'Quiz'];
  const lastEntry = (s) => (Array.isArray(s.hist) && s.hist.length ? s.hist[s.hist.length - 1] : {});
  const isNum = (v) => typeof v === 'number';

  // Eigene Antwort merken (auch über ein Neuladen hinweg)
  const pickKey = (qi) => `qz:${ctx.match.id}:${qi}`;
  function getPick(qi) {
    if (picks.has(qi)) return picks.get(qi);
    try {
      const v = sessionStorage.getItem(pickKey(qi));
      return v == null ? null : Number(v);
    } catch { return null; }
  }
  function setPick(qi, v) {
    if (v == null) picks.delete(qi); else picks.set(qi, v);
    try {
      if (v == null) sessionStorage.removeItem(pickKey(qi));
      else sessionStorage.setItem(pickKey(qi), String(v));
    } catch { /* egal */ }
  }

  async function answer(i) {
    const m = ctx.match;
    if (!m || m.status !== 'active' || m.state.phase !== 'question' || sending) return;
    const qi = Number(m.state.qi);
    if (getPick(qi) != null || m.state['done' + meN()]) return;
    sending = true;
    setPick(qi, i);
    ctx.rerender();
    const res = await ctx.call('quiz_answer', { p_qi: qi, p_choice: i });
    sending = false;
    if (!res) setPick(qi, null); // keine Verbindung: nochmal tippen erlauben
    ctx.rerender();
  }

  // „Los!“ (vor Frage 1), „Weiter“ (beide haben geantwortet) bzw. „Weiter“ (nach der Auflösung)
  const goKey = (s) => `${s.phase}:${Number(s.qi)}`;
  const iAmReady = (s) => !!s['go' + meN()] || goSent.has(goKey(s));
  const bothDone = (s) => s.phase === 'question' && !!s.done1 && !!s.done2;
  const canGo = (s) => s.phase === 'intro' || s.phase === 'reveal' || bothDone(s);

  async function go() {
    const m = ctx.match;
    if (!m || m.status !== 'active' || sending) return;
    const s = m.state;
    if (!canGo(s)) return;
    if (iAmReady(s)) return;
    const k = goKey(s);
    goSent.add(k);
    ctx.rerender();
    const res = await ctx.call('quiz_go', { p_qi: Number(s.qi), p_phase: s.phase });
    if (!res) { goSent.delete(k); ctx.rerender(); }
  }

  function goButtons() {
    return {
      go: h('button', { class: 'btn qz-go', onclick: go }),
      ready: h('div', { class: 'qz-ready' }),
    };
  }

  function updateGo(s) {
    const opp = ctx.opponent;
    const mine = iAmReady(s), theirs = !!s['go' + oppN()];
    const lastQ = s.phase === 'reveal' && Number(s.qi) + 1 >= (Number(s.total) || 7);
    els.go.hidden = false;
    els.go.disabled = mine;
    els.go.textContent = mine ? '✓ Bereit' : s.phase === 'intro' ? 'Los!' : lastQ ? 'Zum Ergebnis' : 'Weiter';
    els.ready.innerHTML = '';
    if (theirs) els.ready.append(nameTag(opp), h('span', { class: 'ok' }, ' ist bereit ✓'));
    else if (mine) els.ready.append(h('span', { class: 'muted' }, 'Warte auf '), nameTag(opp), h('span', { class: 'muted' }, ' …'));
  }

  // ---------- Aufbau der einzelnen Ansichten ----------
  function buildIntro(s) {
    key = 'intro';
    root.innerHTML = '';
    els = { num: h('div', { class: 'qz-bignum' }), ...goButtons() };
    root.append(h('div', { class: 'qz-intro' },
      secretIcon(),
      h('h3', {}, 'Quiz-Duell'),
      h('p', {}, `${Number(s.total) || 7} Fragen · je ${SECONDS.question} Sekunden`),
      h('p', { class: 'muted' }, 'Ihr bekommt beide gleichzeitig dieselbe Frage. Wer mehr richtig hat, gewinnt – Gleichstand ist unentschieden.'),
      s.bottle ? h('p', { class: 'bottle-hint' }, beerIcon(), ' In diesem Quiz steckt eine Bierflaschen-Frage!') : null,
      els.num,
      h('p', { class: 'muted small' }, 'Tippt ihr beide auf „Los!“, geht es sofort los.'),
      els.go, els.ready));
  }

  // Fragezeichen im Countdown: ganz schnell oft antippen … (Geheimnis, siehe eggs.js)
  function secretIcon() {
    const el = h('div', { class: 'qz-icon' }, '❓');
    let taps = [];
    el.addEventListener('click', () => {
      const now = Date.now();
      taps = taps.filter((t) => now - t < 2500).concat(now);
      if (taps.length < 5 || el.classList.contains('nerd')) return;
      el.textContent = '🤓';
      el.classList.add('nerd');
      foundEgg('quiz');
    });
    return el;
  }

  function buildQuestion(s) {
    key = 'q:' + s.qi;
    root.innerHTML = '';
    const [icon, label] = cat(s.cat);
    const answers = (Array.isArray(s.a) ? s.a : []).map((text, i) => {
      const who = h('span', { class: 'qz-who' });
      const b = h('button', { class: 'qz-a', onclick: () => answer(i) },
        h('span', { class: 'qz-l' }, LETTERS[i]), h('span', { class: 'qz-t' }, text), who);
      b.who = who;
      return b;
    });
    els = {
      count: h('div', { class: 'qz-count' }),
      dots: h('div', { class: 'qz-dots' }),
      secs: h('div', { class: 'qz-secs' }),
      answers,
      info: h('div', { class: 'qz-info' }),
      beer: h('div', { class: 'qz-beer', hidden: true }),
      fact: h('div', { class: 'qz-fact', hidden: true }),
      next: h('div', { class: 'qz-next muted' }),
      ...goButtons(),
    };
    root.append(
      h('div', { class: 'qz-top' }, h('div', { class: 'qz-progress' }, els.count, els.dots), els.secs),
      h('div', { class: 'qz-card' },
        h('div', { class: 'qz-cat' }, `${icon} ${label}`),
        els.beer,
        h('div', { class: 'qz-q' }, s.q || ''),
        h('div', { class: 'qz-answers' }, answers)),
      els.info, els.fact, els.go, els.ready, els.next);
  }

  function updateQuestion(s) {
    const me = meN(), op = oppN(), opp = ctx.opponent;
    const qi = Number(s.qi) || 0, total = Number(s.total) || 7;
    els.count.textContent = `Frage ${qi + 1} von ${total}`;

    // Fortschritt: grün = du richtig, rot = du falsch/keine Antwort
    els.dots.innerHTML = '';
    const hist = Array.isArray(s.hist) ? s.hist : [];
    for (let i = 0; i < total; i++) {
      const e = hist[i];
      let cls = '';
      if (e) cls = isNum(e['c' + me]) && e['c' + me] === e.ok ? 'ok' : 'bad';
      if (i === qi) cls += ' cur';
      els.dots.append(h('i', { class: cls.trim() || null }));
    }

    // Bierflaschen-Frage: wer richtig antwortet (bei beiden: der Schnellere), bekommt +1 Bier
    const bt = s.bottle && typeof s.bottle === 'object' ? s.bottle : null;
    const beerQ = !!bt && Number(bt.qi) === qi;
    els.beer.hidden = !beerQ;
    if (beerQ) {
      const by = s.phase === 'reveal' ? bt.by : null;
      els.beer.replaceChildren(beerIcon(), ' ',
        by == null ? h('span', {}, h('b', {}, 'Bierflaschen-Frage: '), 'Wer richtig antwortet – bei beiden der Schnellere –, bekommt +1 Bier.')
          : by === me ? h('b', {}, 'Die Bierflasche gehört dir! +1 Bier')
            : by === op ? h('span', {}, 'Die Bierflasche geht an ', nameTag(opp), '.')
              : h('span', {}, 'Keiner hat die Bierflasche geschnappt.'));
    }

    if (s.phase === 'question') {
      const mine = getPick(qi);
      const done = !!s['done' + me] || mine != null;
      els.answers.forEach((b, i) => {
        b.className = 'qz-a' + (mine === i ? ' picked' : '');
        b.disabled = done;
        b.who.textContent = '';
      });
      els.info.innerHTML = '';
      if (s['done' + op] && !done) els.info.append(nameTag(opp), ' hat schon geantwortet!');
      else if (done) els.info.append(h('span', { class: 'muted' }, s['done' + op] ? 'Beide haben geantwortet – lest die Frage in Ruhe nochmal.' : '✓ Antwort abgegeben'));
      els.fact.hidden = true;
      els.secs.hidden = false;
      if (bothDone(s)) updateGo(s);   // „Weiter“: die Auflösung kommt, wenn beide tippen (oder die Zeit um ist)
      else {
        els.next.textContent = '';
        els.go.hidden = true;
        els.ready.innerHTML = '';
      }
      return;
    }

    // Auflösung
    const e = lastEntry(s);
    const ok = e.ok, mine = e['c' + me], theirs = e['c' + op];
    els.answers.forEach((b, i) => {
      b.className = 'qz-a ' + (i === ok ? 'right' : i === mine ? 'wrong' : 'dim');
      b.disabled = true;
      b.who.textContent = (mine === i ? ctx.me.emoji || '🙂' : '') + (theirs === i ? (opp && opp.emoji) || '❔' : '');
    });
    els.info.innerHTML = '';
    els.info.append(nameTag(opp), ': ',
      !isNum(theirs) ? h('span', { class: 'muted' }, 'keine Antwort')
        : theirs === ok ? h('span', { class: 'ok' }, 'richtig ✓') : h('span', { class: 'qz-bad' }, 'falsch ✗'));
    els.fact.hidden = !e.fact;
    els.fact.textContent = e.fact ? '💡 ' + e.fact : '';
    els.secs.hidden = true;
    updateGo(s);
  }

  function buildEnd(s) {
    const hist = Array.isArray(s.hist) ? s.hist : [];
    key = 'end:' + hist.length;
    root.innerHTML = '';
    const me = meN(), op = oppN(), opp = ctx.opponent;
    root.append(h('h3', { class: 'qz-review-title' }, 'Alle Fragen'));
    if (!hist.length) root.append(h('p', { class: 'muted center' }, 'Es wurde keine Frage aufgelöst.'));
    const line = (p, c, e) => {
      const has = isNum(c), right = has && c === e.ok;
      return h('div', { class: 'qz-line ' + (!has ? 'none' : right ? 'ok' : 'bad') },
        h('span', { class: 'qz-mark' }, !has ? '–' : right ? '✓' : '✗'),
        h('span', { class: 'qz-said' }, nameTag(p), ': ', has ? (e.a || [])[c] : 'keine Antwort'));
    };
    const bt = s.bottle && typeof s.bottle === 'object' ? s.bottle : null;
    const beerLine = (i) => {
      if (!bt || Number(bt.qi) !== i) return null;
      const who = bt.by === me ? ctx.me : bt.by === op ? opp : null;
      return h('span', { class: 'qz-beer-mark' }, ' · ', beerIcon(), who ? [' ', nameTag(who)] : ' keiner');
    };
    hist.forEach((e, i) => {
      const [icon, label] = cat(e.cat);
      root.append(h('div', { class: 'qz-item' },
        h('div', { class: 'qz-cat' }, `${i + 1}. ${icon} ${label}`, e.cut ? ' · abgebrochen, zählt nicht' : '', beerLine(i)),
        h('div', { class: 'qz-q' }, e.q || ''),
        h('div', { class: 'qz-sol' }, '✓ ', (e.a || [])[e.ok] ?? ''),
        line(ctx.me, e['c' + me], e),
        line(opp, e['c' + op], e),
        e.fact ? h('div', { class: 'qz-fact' }, '💡 ', e.fact) : null));
    });
  }

  function updateScores(s) {
    if (scoreEls[1]) scoreEls[1].textContent = String(Number(s.score1) || 0);
    if (scoreEls[2]) scoreEls[2].textContent = String(Number(s.score2) || 0);
  }

  return {
    reviewable: true,
    reviewLabel: 'Fragen ansehen',
    marker(n) {
      const el = h('span', { class: `qz-score p${n}` }, '0');
      scoreEls[n] = el;
      if (ctx.match) updateScores(ctx.match.state || {});
      return el;
    },
    isStale: (old, row) => (Number(row.state.seq) || 0) < (Number(old.state.seq) || 0),
    timerTotal: (m) => SECONDS[m.state.phase] || SECONDS.question,
    showTimer: (m) => m.state.phase === 'question',
    resultDelay: () => 400,
    resultInfo(m) {
      const s = m.state || {};
      const mine = Number(s['score' + meN()]) || 0, theirs = Number(s['score' + oppN()]) || 0;
      return `Richtige Antworten: ${mine} : ${theirs}`;
    },

    status(m) {
      const s = m.state, me = meN(), op = oppN(), opp = ctx.opponent;
      if (s.phase === 'intro') return h('b', {}, 'Gleich geht’s los …');
      if (s.phase === 'question') {
        const done = !!s['done' + me] || getPick(Number(s.qi)) != null;
        if (!done) return h('b', {}, 'Wähle deine Antwort!');
        if (!s['done' + op]) return h('span', {}, 'Warte auf ', nameTag(opp), ' …');
        return iAmReady(s) ? h('span', {}, 'Auflösung, sobald ', nameTag(opp), ' auch „Weiter“ tippt …')
          : h('b', {}, 'Beide haben geantwortet – „Weiter“ zeigt die Lösung.');
      }
      const e = lastEntry(s), c = e['c' + me];
      if (!isNum(c)) return h('b', { class: 'warn' }, 'Zu langsam – keine Antwort.');
      return c === e.ok ? h('b', { class: 'ok' }, 'Richtig! 🎉') : h('b', { class: 'qz-bad' }, 'Leider falsch.');
    },

    render(m) {
      const s = m.state || {};
      updateScores(s);
      if (m.status !== 'active') {
        const hist = Array.isArray(s.hist) ? s.hist : [];
        if (key !== 'end:' + hist.length) buildEnd(s);
        return;
      }
      if (s.phase === 'intro') {
        if (key !== 'intro') buildIntro(s);
        updateGo(s);
        return;
      }
      if (s.phase === 'question' || s.phase === 'reveal') {
        if (key !== 'q:' + s.qi) buildQuestion(s);
        updateQuestion(s);
      }
    },

    tick(m) {
      if (m.status !== 'active') return;
      const s = m.state;
      const dl = ts(m.turn_deadline);
      if (Number.isNaN(dl)) return;
      const now = ctx.serverNow();
      const left = Math.max(0, (dl - now) / 1000);
      if (s.phase === 'intro' && key === 'intro') els.num.textContent = String(Math.max(1, Math.ceil(left)));
      if (key === 'q:' + s.qi) {
        if (s.phase === 'question') {
          els.secs.textContent = `${Math.ceil(left)} s`;
          els.secs.classList.toggle('low', left < 6);
          if (bothDone(s)) els.next.textContent = left < 1 ? 'Auflösung kommt …' : `Auflösung spätestens in ${Math.ceil(left)} s`;
        } else if (s.phase === 'reveal') {
          const lastQ = Number(s.qi) + 1 >= (Number(s.total) || 7);
          els.next.textContent = left < 1 ? (lastQ ? 'Gleich kommt das Ergebnis …' : 'Nächste Frage kommt …')
            : `${lastQ ? 'Ergebnis' : 'Nächste Frage'} automatisch in ${Math.ceil(left)} s`;
        }
      }
      // Der Server schaltet beim nächsten Herzschlag weiter: kurz nach Ablauf anstupsen.
      // Beim Warten auf den Gegner öfter nachfragen (falls Live-Updates nicht ankommen).
      const waiting = (s.phase === 'question' && s['done' + meN()] && !s['done' + oppN()])
        || (canGo(s) && iAmReady(s) && !s['go' + oppN()]);
      if ((now > dl + 1300 || waiting) && Date.now() - lastPoke > (waiting ? 2000 : 1500)) {
        lastPoke = Date.now();
        ctx.refresh();
      }
    },
  };
}
