// Spielregeln und Tutorial-Schritte – nur Text, damit man sie leicht ändern kann.
// art: Name des Bildes in tutorial-art.js

export const GENERAL = [
  'Sieg 3 Punkte · Unentschieden 1 · Niederlage 0.',
  'Höchstens 3 Wertungsspiele hintereinander gegen denselben Kollegen. Danach sind es Freundschaftsspiele (zählen nicht) – bis einer von euch gegen jemand anderen gespielt hat oder um 0 Uhr ein neuer Tag beginnt. Ein Spiel über Mitternacht zählt noch zum alten Tag.',
  'Gespielt wird live: Wer die App länger als 60 Sekunden verlässt, verliert. Sind beide länger als 3 Minuten weg, wird das Spiel abgebrochen und zählt nicht.',
  '„Aufgeben“ zählt als Niederlage.',
  'Pro Spiel kannst du 3 Emojis schicken, dazu 1 mit der Einladung und 1 nach dem Spiel.',
  'In jeder Season wird neu gezählt. Platz 1 bis 3 bekommen Pokale, Bier und Extrapunkte für die ewige Tabelle (+15, +10, +5), Platz 1 die Krone 👑 und ein eigenes Emoji.',
];

// So verdienst du Bier – muss zur Datenbank passen (register, private.sync_tokens, private.match_bonus,
// close_season). [Symbol, Text, Bier]; Symbol 'beer' = Bild der Bierflasche. Easter Eggs stehen hier absichtlich nicht.
export const EARN = [
  ['🎁', 'Startgeschenk', '3'],
  ['🏆', 'Alle 5 Siege in Wertungsspielen', '+1'],
  ['🔥', '3 Siege am Stück (6 am Stück noch mal usw.)', '+1'],
  ['🫂', 'Trostpreis: alle 10 Niederlagen', '+1'],
  ['🥇', 'Season-Ende: Platz 1 · 2 · 3', '+5 · +3 · +1'],
];
export const EARN_GAME = [
  ['beer', 'Bierflasche im Spiel: in etwa jedem 2. Spiel ist eine versteckt – wer sie zuerst erwischt', '+1'],
  ['🧠', 'Quiz: alle 7 Fragen richtig', '+2'],
  ['🏅', 'Rekord gebrochen: du verbesserst den King-Rekord eines Spiels oder die längste Siegesserie', '+3'],
  ['🚢', 'Weiße Weste: Schiffe versenken gewinnen, ohne dass eins deiner Schiffe sinkt', '+2'],
  ['🔴', 'Blitzsieg: 4 gewinnt mit höchstens 6 eigenen Steinen gewinnen', '+1'],
  ['🦘', 'Ohne Absturz: Hüpf-Rennen gewinnen, ohne einmal runterzufallen', '+1'],
  ['👑', 'Königsmörder: gegen die aktuelle Nummer 1 der Season-Tabelle gewinnen', '+1'],
];
export const EARN_NOTES = [
  'Bierflaschen und Boni gibt es in Wertungs- und Freundschaftsspielen, beim Üben nicht.',
  'Siege, Serien, Trostpreis und Rekorde zählen nur in Wertungsspielen.',
  'Weiße Weste, Blitzsieg, Ohne Absturz und Königsmörder gibt es nur, wenn du wirklich gewinnst – nicht, wenn der andere aufgibt oder die App verlässt.',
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
      'In etwa jedem 2. Spiel steht in der oberen Hälfte eine Bierflasche: Wessen Stein dort landet, bekommt +1 Bier.',
      'Blitzsieg: Gewinnst du mit höchstens 6 eigenen Steinen, gibt es +1 Bier extra.',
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
      'In etwa jedem 2. Spiel ist eine Bierflasche versteckt – auf beiden Meeren im selben Feld und immer auf Wasser: nie auf einem Schiff und fast immer auch nicht direkt daneben, damit ihr beide sie erreichen könnt. Wer dieses Feld zuerst beschießt, bekommt +1 Bier. Es ist ein ganz normaler Schuss. Findet sie keiner, wird sie am Ende gezeigt.',
      'Weiße Weste: Gewinnst du, ohne dass eins deiner Schiffe versenkt wurde, gibt es +2 Bier extra.',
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
      'Für jede Frage habt ihr 30 Sekunden. Keine Antwort zählt als falsch.',
      'Haben beide geantwortet, bleibt die Frage stehen und die Zeit läuft weiter – so könnt ihr sie in Ruhe nochmal lesen. Tippt ihr beide auf „Weiter“, kommt sofort die Auflösung, sonst wenn die Zeit um ist.',
      'In der Auflösung seht ihr die Lösung, was der andere getippt hat, und eine kurze Erklärung. Tippt ihr beide auf „Weiter“, kommt sofort die nächste Frage (sonst nach 8 Sekunden). Vor der ersten Frage startet „Los!“ das Quiz.',
      'Jede richtige Antwort gibt einen Punkt. Wer mehr richtig hat, gewinnt – Gleichstand ist unentschieden.',
      'Themen pro Spiel: 2 × Liebe & Sex, 2 × Körper & Klo und 3 Fragen aus den anderen Themen.',
      'In etwa jedem 2. Spiel ist eine der Fragen eine Bierflaschen-Frage: Wer sie richtig beantwortet, bekommt +1 Bier – habt ihr beide recht, der Schnellere.',
      'Alle 7 Fragen richtig: +2 Bier extra.',
    ],
    records: { best: ['🧠', 'Meiste richtige Antworten', (v, times) => `${v} von 7${v >= 7 && times > 1 ? ` · ${times}×` : ''}`] },
    tutorial: [
      { art: 'qzSame', title: 'Gleiche Frage, gleiche Zeit', text: 'Ihr bekommt beide gleichzeitig dieselbe Frage mit 4 Antworten und habt 30 Sekunden Zeit.' },
      { art: 'qzPick', title: 'Antworten', text: 'Tippe auf deine Antwort. Danach siehst du die Lösung und was dein Gegner getippt hat.' },
      { art: 'qzScore', title: 'Punkte sammeln', text: 'Jede richtige Antwort gibt einen Punkt. Nach 7 Fragen gewinnt, wer mehr richtig hat.' },
      { art: 'qzNext', title: 'Weiter, wenn ihr so weit seid', text: 'Haben beide geantwortet, bleibt die Frage stehen, bis ihr beide „Weiter“ tippt – dann kommt die Lösung. Danach bringt euch „Weiter“ von beiden sofort zur nächsten Frage.' },
    ],
  },
  jump: {
    rules: [
      'Ihr hüpft gleichzeitig auf derselben Strecke nach oben – jedes Rennen ist eine neue Zufallsstrecke.',
      'Halte die linke oder rechte Bildschirmhälfte gedrückt, um zu lenken. Gesprungen wird von allein.',
      'Wer rechts rausspringt, kommt links wieder rein (und umgekehrt).',
      'Federn schießen dich hoch, brüchige Plattformen halten nur einen Sprung, manche Plattformen bewegen sich.',
      'Vorsicht, Fallen: Manche Federn brechen samt Plattform weg, und ein paar ganz normal aussehende Plattformen sind morsch. Du fällst durch – nach 5 Sekunden wächst die Plattform nach. Die Fallen sind bei euch beiden an derselben Stelle.',
      'In den Schatztruhen steckt eine Überraschung: Störaktionen gegen deinen Gegner – ❄️ Einfrieren (2 s), 🖋️ Tintenklecks (3 s), 🔄 links und rechts vertauscht (4 s), 🪨 schwer, also nur ⅔ so hoch (4 s), 🌬️ Windstoß (3 s), 🔦 Licht aus (3 s), 💣 Falltür (seine nächste Plattform bricht weg) – oder etwas für dich: ein 🛡️ Schild, das die nächste Störaktion abwehrt, oder ein 🚀 Mini-Jetpack (1 s nach oben).',
      'Eigentor: Ab und zu (etwa jedes 5. Mal) geht eine Störaktion nach hinten los und trifft dich selbst. Ein Schild schützt auch davor.',
      '5 Fahnen teilen die Strecke. Fällst du runter, geht es an der letzten Fahne weiter.',
      'Wer weit hinten liegt, bekommt alle 10 Sekunden einen ⚡ Booster: 3 höhere, schnellere Sprünge.',
      'In etwa jedem 2. Rennen schwebt irgendwo an einer schwer erreichbaren Stelle eine Bierflasche: Wer sie zuerst berührt, bekommt +1 Bier – beim anderen ist sie dann weg.',
      'Wer zuerst im Ziel ist, gewinnt. Unentschieden ist es nur bei exakt gleicher Zeit auf die Zehntelsekunde (z. B. 61,3 s und 61,3 s – bei 61,3 s gegen 61,4 s gewinnt der Schnellere) oder wenn nach 3 Minuten keiner im Ziel ist.',
      'Ohne Absturz: Gewinnst du, ohne einmal runterzufallen, gibt es +1 Bier extra.',
    ],
    records: { fast: ['⚡', 'Bestzeit', (v) => `${(Math.round(v / 100) / 10).toFixed(1).replace('.', ',')} s`] },
    practice: true,
    tutorial: [
      { art: 'jpSteer', title: 'Lenken', text: 'Halte die linke oder rechte Hälfte gedrückt, um zu lenken. Gesprungen wird von allein.' },
      { art: 'jpUp', title: 'Nach oben', text: 'Spring von Plattform zu Plattform nach oben. Rechts raus = links wieder rein. Federn schießen dich hoch.' },
      { art: 'jpChest', title: 'Schatztruhen', text: 'Spring in eine Truhe: Meist steckt eine Störaktion für deinen Gegner drin – oder ein Schild oder Jetpack für dich. Ab und zu geht eine Störaktion nach hinten los!' },
      { art: 'jpGoal', title: 'Ab ins Ziel', text: 'Fällst du runter, geht es an der letzten Fahne weiter. Wer zuerst im Ziel ist, gewinnt.' },
    ],
  },
};

// records: der Hauptrekord des Spiels – wer ihn hält, ist dort King 👑. [Symbol, Name, Wert als Text (Wert, wie oft)]
// Rekorde, die es bei jedem Spiel gibt
export const COMMON_RECORDS = {
  streak: ['🔥', 'Längste Siegesserie', (v) => `${v} ${Number(v) === 1 ? 'Sieg' : 'Siege'}`],
  plays: ['🎮', 'Dauerbrenner', (v) => `${v} ${Number(v) === 1 ? 'Spiel' : 'Spiele'}`],
};
