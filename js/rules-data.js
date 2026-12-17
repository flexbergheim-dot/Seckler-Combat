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
  ['🔥', 'Siegesserie: 3 Siege am Stück', '+2'],
  ['🔥', '6 Siege am Stück', '+4'],
  ['🔥', '9 Siege am Stück', '+8'],
  ['🔥', '12 Siege am Stück – und danach alle 3 weiteren Siege', '+16'],
  ['🫂', 'Trostpreis: alle 10 Niederlagen', '+1'],
  ['🥇', 'Season-Ende: Platz 1 · 2 · 3', '+5 · +3 · +1'],
];
export const EARN_GAME = [
  ['beer', 'Bierflasche im Spiel: in etwa jedem 2. Spiel ist eine versteckt – wer sie zuerst erwischt', '+1'],
  ['🏅', 'Rekord gebrochen: du verbesserst den King-Rekord eines Spiels oder die längste Siegesserie', '+3'],
  ['👑', 'Königsmörder: gegen die aktuelle Nummer 1 der Season-Tabelle gewinnen', '+1'],
  ['🧠', 'Quiz: 4 bis 6 Fragen richtig', '+1'],
  ['🍻', 'Sixpack im Quiz: alle 7 Fragen richtig', '+6'],
  ['🚢', 'Schiffe versenken gewinnen und dabei nur 1 eigenes Schiff verlieren', '+1'],
  ['🚢', 'Weiße Weste: Schiffe versenken gewinnen, ohne dass eins deiner Schiffe sinkt', '+2'],
  ['🍻', 'Sixpack bei Schiffe versenken: gewinnen, ohne dass deine Schiffe auch nur einmal getroffen werden – die Weiße Weste gibt es dazu', '+6'],
  ['🔴', 'Blitzsieg: 4 gewinnt mit 7 oder 8 eigenen Steinen gewinnen', '+1'],
  ['🍻', 'Sixpack bei 4 gewinnt: mit höchstens 6 eigenen Steinen gewinnen', '+6'],
  ['🦘', 'Ohne Absturz: Hüpf-Rennen gewinnen, ohne einmal runterzufallen', '+1'],
  ['🍻', 'Sixpack beim Hüpf-Rennen: gewinnen, ohne runterzufallen und ohne eine einzige Truhe – Ohne Absturz gibt es dazu', '+6'],
  ['🏃', 'Marathon: bei „Nicklas sucht“ nach mehr als 2 Minuten gewinnen', '+1'],
  ['🍻', 'Sixpack bei „Nicklas sucht“: nach mehr als 2 Minuten gewinnen, ohne eine Truhe geöffnet zu haben – den Marathon gibt es dazu', '+6'],
];
export const EARN_NOTES = [
  'Bierflaschen gibt es in Wertungs- und Freundschaftsspielen, beim Üben nicht.',
  'Alles andere – Boni, Sixpacks, Siege, Serien, Trostpreis und Rekorde – gibt es nur in Wertungsspielen.',
  'Zum Sixpack gibt es Weiße Weste, Ohne Absturz und Marathon dazu. Im Quiz und bei 4 gewinnt gibt es dagegen nur das Sixpack (nicht noch +1). Königsmörder und Rekorde gibt es immer obendrauf.',
  'Die Boni fürs Gewinnen gibt es nur, wenn du wirklich gewinnst – nicht, wenn der andere aufgibt oder die App verlässt. Die Quiz-Boni bekommt ihr beide, egal wer gewinnt – wenn alle 7 Fragen gespielt wurden.',
];

// Wofür es das Sixpack gab – steht am Spielende unter dem großen Sixpack
export const SIXPACK_WHY = {
  quiz: 'Alle 7 Fragen richtig',
  battleship: 'Gewonnen ohne einen einzigen Treffer auf die eigenen Schiffe',
  connect4: 'Gewonnen mit höchstens 6 eigenen Steinen',
  jump: 'Gewonnen ohne Absturz und ohne eine Truhe',
  hide: 'Über 2 Minuten versteckt – ohne eine Truhe',
};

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
      'Nur in Wertungsspielen: Gewinnst du mit 7 oder 8 eigenen Steinen, gibt es +1 Bier (Blitzsieg) – mit höchstens 6 Steinen sogar ein Sixpack (+6 Bier).',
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
      'Nur in Wertungsspielen: Gewinnst du und hast nur 1 Schiff verloren, gibt es +1 Bier. Ohne ein einziges versenktes Schiff (Weiße Weste) gibt es +2 Bier – und wurde keins deiner Schiffe auch nur getroffen, kommt ein Sixpack dazu (+6 Bier, zusammen +8).',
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
      'Nur in Wertungsspielen, für euch beide, egal wer gewinnt: 4 bis 6 richtige Antworten +1 Bier, alle 7 richtig ein Sixpack (+6 Bier).',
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
      'Nur in Wertungsspielen: Gewinnst du, ohne einmal runterzufallen, gibt es +1 Bier (Ohne Absturz) – hast du dabei auch keine einzige Truhe benutzt, kommt ein Sixpack dazu (+6 Bier, zusammen +7).',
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
  hide: {
    rules: [
      'Ihr versteckt euch gleichzeitig auf derselben Karte: ein Strand bei Nacht mit Strandkörben, Bierkisten und Dünengras. Jedes Spiel ist eine neue Zufallskarte.',
      'Nicklas 👀 läuft mit einer Taschenlampe herum. Der Lichtkegel reicht etwa 5 Kästchen weit und ist 70° breit. Steht deine Figur darin, hat Nicklas dich sofort entdeckt.',
      'Mit dem Steuerkreuz unter der Karte läufst du Kästchen für Kästchen nach oben, unten, links oder rechts. Gedrückt halten = weiterlaufen.',
      'Über Hindernisse kommt keiner drüber – weder ihr noch Nicklas. Und der Lichtkegel kommt nicht hindurch: Hinter einem Hindernis bist du sicher.',
      'Ihr startet beide auf demselben Platz, Nicklas auf der anderen Seite der Karte. Nicklas läuft eine feste Zufallsrunde – bei euch beiden dieselbe – und achtet nicht auf euch: bleibt stehen, schaut sich um und dreht sich manchmal blitzschnell um.',
      'Ab 0:20 wird Nicklas alle 10 Sekunden ein bisschen schneller und dreht sich immer öfter um – am Ende ist Nicklas doppelt so schnell. Oben neben der Uhr steht, wie schnell gerade (z. B. ⚡ 1,5×). Der Lichtkegel bleibt gleich groß, und du bist immer noch schneller als Nicklas.',
      'Alle 10 Sekunden blinken 2–3 Hindernisse 3 Sekunden lang und verschwinden dann – bei euch beiden dieselben. Mindestens 10 bleiben immer stehen.',
      'Ihr seht euch gegenseitig halb durchsichtig und könnt durcheinander durchlaufen.',
      'Schatztruhen: Am Anfang liegen 4 auf der Karte, danach kommt alle 15 Sekunden eine dazu (höchstens 6 gleichzeitig). Wer zuerst draufläuft, bekommt sie.',
      'In den Truhen steckt: 👟 Turbo (3 s schneller), 👻 Tarnkappe (4 s unsichtbar für Nicklas – in der letzten Sekunde flackert deine Figur, und endet die Tarnkappe im Lichtkegel, bist du entdeckt), 🧊 Einfrieren (dein Gegner hängt 2 s fest), 🔀 Pfeile vertauscht (beim Gegner 4 s lang), 🌫️ Nebel (dein Gegner sieht 3 s fast nichts) oder 🔦 Rampenlicht.',
      '🔦 Rampenlicht: 3 Sekunden lang schützt ein Drittel der Hindernisse keinen – bei euch beiden, auch dich selbst. Diese Hindernisse leuchten und werden durchsichtig, und oben steht, von wem das Rampenlicht kommt.',
      'Wer zuerst entdeckt wird, verliert. Werdet ihr in derselben Zehntelsekunde entdeckt, ist es unentschieden – genauso, wenn Nicklas nach 3 Minuten keinen entdeckt hat.',
      'In etwa jedem 2. Spiel taucht nach 20–40 Sekunden eine Bierflasche auf, 2–3 Kästchen hinter Nicklas: Wer sie zuerst erreicht, bekommt +1 Bier – beim anderen ist sie dann weg.',
      'Nur in Wertungsspielen: Gewinnst du nach mehr als 2 Minuten, gibt es +1 Bier (Marathon) – hast du dabei keine einzige Truhe geöffnet, kommt ein Sixpack dazu (+6 Bier, zusammen +7).',
      'Am Ende kommt die Enthüllung: Die letzten 3 Sekunden laufen in Zeitlupe noch einmal ab, und der Lichtkegel blitzt rot auf, wenn er jemanden erwischt.',
    ],
    records: { best: ['🫣', 'Längstes Versteck', (v) => hiddenTime(v)] },
    practice: true,
    tutorial: [
      { art: 'hdMove', title: 'Laufen', text: 'Lauf mit dem Steuerkreuz Kästchen für Kästchen. Gedrückt halten = weiterlaufen. Über Hindernisse kommt keiner drüber.' },
      { art: 'hdCone', title: 'Raus aus dem Licht', text: 'Nicklas 👀 läuft mit einer Taschenlampe herum. Wer im Lichtkegel steht, ist entdeckt. Hinter Hindernissen bist du sicher – aber alle 10 Sekunden verschwinden ein paar.' },
      { art: 'hdChest', title: 'Schatztruhen', text: 'Lauf auf eine Truhe: Turbo oder Tarnkappe für dich, Einfrieren, vertauschte Pfeile oder Nebel gegen deinen Gegner – oder Rampenlicht für beide.' },
      { art: 'hdLast', title: 'Wer zuerst entdeckt wird, verliert', text: 'Ab 0:20 wird Nicklas alle 10 Sekunden ein bisschen schneller – am Ende doppelt so schnell. Hat Nicklas nach 3 Minuten keinen von euch entdeckt, ist es unentschieden.' },
    ],
  },
};

// Nicklas sucht: so lange war man versteckt (Sekunden) als Text, z. B. 161 -> „2:41 min“
export const hiddenTime = (v) => `${Math.floor(v / 60)}:${String(Math.floor(v % 60)).padStart(2, '0')} min`;

// records: der Hauptrekord des Spiels – wer ihn hält, ist dort King 👑. [Symbol, Name, Wert als Text (Wert, wie oft)]
// Rekorde, die es bei jedem Spiel gibt
export const COMMON_RECORDS = {
  streak: ['🔥', 'Längste Siegesserie', (v) => `${v} ${Number(v) === 1 ? 'Sieg' : 'Siege'}`],
  plays: ['🎮', 'Dauerbrenner', (v) => `${v} ${Number(v) === 1 ? 'Spiel' : 'Spiele'}`],
};
