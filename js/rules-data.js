// Spielregeln und Tutorial-Schritte – nur Text, damit man sie leicht ändern kann.
// art: Name des Bildes in tutorial-art.js

export const GENERAL = [
  'Sieg 3 Punkte · Unentschieden 1 · Niederlage 0.',
  'Höchstens 3 Wertungsspiele hintereinander gegen denselben Kollegen. Danach sind es Freundschaftsspiele (zählen nicht) – bis einer von euch gegen jemand anderen gespielt hat oder um 0 Uhr ein neuer Tag beginnt. Ein Spiel über Mitternacht zählt noch zum alten Tag.',
  'Gespielt wird live: Wer die App länger als 60 Sekunden verlässt, verliert. Sind beide länger als 3 Minuten weg, wird das Spiel abgebrochen und zählt nicht.',
  '„Aufgeben“ zählt als Niederlage.',
  'Pro Spiel kannst du 3 Emojis schicken, dazu 1 mit der Einladung und 1 nach dem Spiel.',
  'In jeder Season wird neu gezählt. Platz 1 bis 3 bekommen Pokale und Tokens, Platz 1 die Krone 👑 und ein eigenes Emoji.',
];

export const RULES = {
  connect4: {
    rules: [
      'Spielfeld mit 7 Spalten und 6 Reihen.',
      'Tippe auf eine Spalte: Dein Stein fällt ins unterste freie Feld.',
      'Ihr zieht abwechselnd. Wer anfängt, entscheidet der Zufall.',
      'Für jeden Zug hast du 20 Sekunden – sonst setzt die App einen zufälligen Stein für dich.',
      'Wer zuerst 4 eigene Steine in einer Reihe hat – waagerecht, senkrecht oder schräg –, gewinnt.',
      'Ist das Feld voll und keiner hat 4 in einer Reihe, ist es unentschieden.',
    ],
    records: { fast: ['⚡', 'Schnellster Sieg', (v) => `${v} Steine`] },
    tutorial: [
      { art: 'c4Drop', title: 'Stein einwerfen', text: 'Tippe auf eine Spalte – dein Stein fällt ins unterste freie Feld.' },
      { art: 'c4Turns', title: 'Abwechselnd ziehen', text: 'Ihr seid abwechselnd dran. Für jeden Zug hast du 20 Sekunden, sonst setzt die App einen zufälligen Stein für dich.' },
      { art: 'c4Four', title: 'Vier in einer Reihe', text: '4 eigene Steine in einer Reihe gewinnen – waagerecht, senkrecht oder schräg.' },
      { art: 'c4Full', title: 'Feld voll?', text: 'Ist das Feld voll und keiner hat 4 in einer Reihe, ist es unentschieden.' },
    ],
  },
  battleship: {
    rules: [
      'Jeder hat ein Feld mit 8 × 8 Kästchen und 5 Schiffe: 4, 3, 3, 2 und 2 Kästchen lang.',
      'Zuerst stellt ihr eure Flotte auf: Schiffe dürfen sich nicht berühren – auch nicht über Eck. Dafür habt ihr 60 Sekunden, danach setzt die App den Rest zufällig.',
      'Dann schießt ihr abwechselnd auf das Feld des Gegners. Wer anfängt, entscheidet der Zufall.',
      'Treffer = du darfst gleich nochmal schießen. Daneben = dein Gegner ist dran.',
      'Für jeden Schuss hast du 20 Sekunden – sonst schießt die App zufällig für dich.',
      'Wer zuerst alle Schiffe des Gegners versenkt, gewinnt.',
    ],
    records: { fast: ['⚡', 'Schnellster Sieg', (v) => `${v} Schüsse`] },
    tutorial: [
      { art: 'bsPlace', title: 'Flotte aufstellen', text: 'Stelle deine 5 Schiffe auf. Sie dürfen sich nicht berühren – auch nicht über Eck. Du hast 60 Sekunden.' },
      { art: 'bsShoot', title: 'Schießen', text: 'Tippe auf ein Feld beim Gegner. Daneben? Dann ist dein Gegner dran.' },
      { art: 'bsHit', title: 'Treffer = nochmal', text: 'Bei einem Treffer darfst du gleich nochmal schießen.' },
      { art: 'bsSunk', title: 'Alle versenkt', text: 'Wer zuerst alle Schiffe des Gegners versenkt, gewinnt.' },
    ],
  },
  quiz: {
    rules: [
      '7 Fragen mit je 4 Antworten. Ihr bekommt beide gleichzeitig dieselbe Frage.',
      'Für jede Frage habt ihr 15 Sekunden. Keine Antwort zählt als falsch.',
      'Nach jeder Frage seht ihr die Lösung, was der andere getippt hat, und eine kurze Erklärung.',
      'Tippt ihr beide auf „Weiter“, kommt sofort die nächste Frage (sonst nach 8 Sekunden). Vor der ersten Frage startet „Los!“ das Quiz.',
      'Jede richtige Antwort gibt einen Punkt. Wer mehr richtig hat, gewinnt – Gleichstand ist unentschieden.',
      'Themen pro Spiel: 2 × Liebe & Sex, 2 × Körper & Klo und 3 Fragen aus den anderen Themen.',
    ],
    records: { best: ['🧠', 'Meiste richtige Antworten', (v) => `${v} von 7`] },
    tutorial: [
      { art: 'qzSame', title: 'Gleiche Frage, gleiche Zeit', text: 'Ihr bekommt beide gleichzeitig dieselbe Frage mit 4 Antworten und habt 15 Sekunden Zeit.' },
      { art: 'qzPick', title: 'Antworten', text: 'Tippe auf deine Antwort. Danach siehst du die Lösung und was dein Gegner getippt hat.' },
      { art: 'qzScore', title: 'Punkte sammeln', text: 'Jede richtige Antwort gibt einen Punkt. Nach 7 Fragen gewinnt, wer mehr richtig hat.' },
      { art: 'qzNext', title: 'Schneller weiter', text: 'Tippt ihr beide auf „Weiter“, kommt sofort die nächste Frage. Vor der ersten Frage startet „Los!“ das Quiz.' },
    ],
  },
  jump: {
    rules: [
      'Ihr hüpft gleichzeitig auf derselben Strecke nach oben – jedes Rennen ist eine neue Zufallsstrecke.',
      'Halte die linke oder rechte Bildschirmhälfte gedrückt, um zu lenken. Gesprungen wird von allein.',
      'Wer rechts rausspringt, kommt links wieder rein (und umgekehrt).',
      'Federn schießen dich hoch, brüchige Plattformen halten nur einen Sprung, manche Plattformen bewegen sich.',
      'In den Schatztruhen steckt eine Überraschung: Störaktionen gegen deinen Gegner – ❄️ Einfrieren (2 s), 🖋️ Tintenklecks (3 s), 🔄 links und rechts vertauscht (4 s), 🪨 schwer, also nur ⅔ so hoch (4 s) – oder ein 🛡️ Schild, das die nächste Störaktion abwehrt.',
      '5 Fahnen teilen die Strecke. Fällst du runter, geht es an der letzten Fahne weiter.',
      'Wer weit hinten liegt, bekommt alle 10 Sekunden einen 🚀 Booster: 3 höhere, schnellere Sprünge.',
      'Wer zuerst im Ziel ist, gewinnt. Weniger als eine halbe Sekunde Abstand ist unentschieden – nach 3 Minuten ohne Ziel auch.',
    ],
    records: { fast: ['⚡', 'Bestzeit', (v) => `${(v / 1000).toFixed(1).replace('.', ',')} s`] },
    practice: true,
    tutorial: [
      { art: 'jpSteer', title: 'Lenken', text: 'Halte die linke oder rechte Hälfte gedrückt, um zu lenken. Gesprungen wird von allein.' },
      { art: 'jpUp', title: 'Nach oben', text: 'Spring von Plattform zu Plattform nach oben. Rechts raus = links wieder rein. Federn schießen dich hoch.' },
      { art: 'jpChest', title: 'Schatztruhen', text: 'Spring in eine Truhe: Meist steckt eine Störaktion für deinen Gegner drin – oder ein Schild für dich.' },
      { art: 'jpGoal', title: 'Ab ins Ziel', text: 'Fällst du runter, geht es an der letzten Fahne weiter. Wer zuerst im Ziel ist, gewinnt.' },
    ],
  },
};

// Rekorde, die es bei jedem Spiel gibt
export const COMMON_RECORDS = {
  streak: ['🔥', 'Längste Siegesserie', (v) => `${v} ${Number(v) === 1 ? 'Sieg' : 'Siege'}`],
  plays: ['🎮', 'Dauerbrenner', (v) => `${v} ${Number(v) === 1 ? 'Spiel' : 'Spiele'}`],
};
