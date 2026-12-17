# Seckler Combat

Minispiele für Kollegen, live 1 gegen 1, mit Seasons, Tabelle, Bier und Emoji-Shop.

## Aufbau
- `index.html`, `css/`, `js/`: die App (läuft über GitHub Pages)
- `supabase/setup.sql`: Datenbank – im Supabase SQL Editor komplett ausführen (auch für Updates;
  das Skript kann beliebig oft laufen und behält alle Daten)
- `js/config.js`: Supabase-Verbindung, Namensfarben, Season-Farben, Spieleliste, Emoji-Limits
- `js/core.js`: gemeinsamer Zustand und Daten-Laden (Spieler, Seasons, Bier, Shop)
- `js/app.js`: Start, Anmeldung, Tabs (Lobby · Tabelle · Spielregeln · Shop), Menü, Herausforderungen
- `js/match.js`: Spielrahmen (Verbindung, Ergebnis, Emojis im Spiel); die Spiele selbst in
  `connect4.js`, `battleship.js`, `quiz.js`, `jump.js` (+ `jump-engine.js`), `hide.js` (+ `hide-engine.js`)
- `js/profile.js`, `js/table.js`, `js/shop.js`, `js/admin.js`: Profil, Tabelle/Seasons, Shop, Admin
- `js/rules-data.js`: alle Regel-Texte, Tutorial-Schritte und Rekorde (nur Text, leicht zu ändern)
- `js/rules.js`, `js/tutorial-art.js`: Spielregeln-Tab, Tutorials und ihre Bilder
- `js/practice.js`: Hüpf-Rennen und Nicklas sucht alleine üben (zählt nicht)
- `js/emojis.js`: großes Emoji in der Mitte, Emoji-Regen, Schatztruhe, Sixpack am Spielende, Emoji-Auswahl
- `js/brand.js`: Sansibar-Grafiken – Säbel, Schriftzug, die eigenen Emojis ⚔️ (Säbel) und 🏴‍☠️ (Flagge),
  das Bierflaschen-Bild, das Sixpack und die kleinen Verstecke in den Spielen; `icons/`: App-Symbole

## Später ändern
- Emojis im Shop: in der App unter Menü → Admin → Shop verwalten. Dort lassen sich Emojis hinzufügen und
  mit „Ändern“ bearbeiten: Zeichen, Preis, „für immer“ oder „nur in der laufenden Season“, „in die nächste
  Season mitnehmen“, im Shop oder nicht. Emojis abgeschlossener Seasons sind gesperrt. Bekommt ein schon
  gekauftes Emoji ein neues Zeichen, behalten die Käufer das alte; im Shop steht dann ein neues.
- Season starten (Name, Motto, Farbe, letzter Tag, 3 Season-Emojis, Sieger-Emoji): Menü → Admin
- Regeln und Tutorials: `js/rules-data.js`
- 3er-Regel (Anzahl, Uhrzeit für den neuen Tag): `private.pair_limit()` und `private.pair_reset_hour()`
  in `supabase/setup.sql`, dazu den Regeltext in `js/rules-data.js`
- Tabs: Liste `TABS` oben in `js/app.js`
- Aussehen: `css/style.css` (Farben ganz oben)
- Eigene Emojis (welches Zeichen durch welches Bild ersetzt wird): Liste `CUSTOM_EMOJIS` in `js/brand.js`
- Kleine Geheimnisse: `js/eggs.js` und `public.easter_egg` in `supabase/setup.sql` (was sie sind, steht
  absichtlich nirgends)
- Wie oft eine Bierflasche im Spiel steckt (jetzt etwa jedes 2. Spiel): `v_bottle` in
  `public.respond_challenge`; Bier-Boni und Sixpacks: `private.match_bonus`; Siegesserie: `private.sync_tokens`;
  Texte dazu in `js/rules-data.js` (`EARN`, `EARN_GAME`, `SIXPACK_WHY`)
- Hüpf-Rennen: Eigentor-Chance, Dauer der Störaktionen, Nachwachsen der Fallen: oben in `js/jump-engine.js`
- Nicklas sucht: Größe des Lichtkegels, Tempo, Truhen, wie oft Hindernisse verschwinden: oben in
  `js/hide-engine.js` (Truhen-Zeiten und Spieldauer stehen auch in `public.hide_chest` bzw.
  `private.hide_start` in `supabase/setup.sql`)
- Admin festlegen: im Supabase SQL Editor bei der eigenen Zeile in `players` `is_admin` auf `true` setzen

## Regeln
- Sieg 3 · Unentschieden 1 · Niederlage 0
- Max. 3 Wertungsspiele am Stück gegen denselben Gegner. Danach Freundschaftsspiel, bis einer von
  beiden gegen jemand anderen gespielt hat oder um 0 Uhr (deutsche Zeit) ein neuer Tag beginnt.
  Ein Spiel zählt zu dem Tag, an dem es gestartet wurde. Im Spielen-Fenster, in der Gegner-Liste
  und in der Einladung steht vorher „Wertungsspiel 2 von 3“ bzw. „Freundschaftsspiel“.
- 20 Sekunden pro Zug (sonst zufälliger Zug), wer länger als 60 Sekunden weg ist, verliert.
  Sind beide länger als 3 Minuten weg, wird das Spiel abgebrochen.
- 4 gewinnt: 7×6 Felder, wer anfängt, entscheidet der Zufall.
- Schiffe versenken: 8×8 Felder, Flotte 4-3-3-2-2, 1 Feld Abstand, Treffer = nochmal schießen,
  60 Sekunden zum Setzen (danach setzt die App den Rest zufällig).
- Quiz-Duell: 7 Fragen, beide gleichzeitig, je 30 Sekunden, 4 Antworten. Mehr richtige Antworten
  gewinnt, Gleichstand = unentschieden. Vor Frage 1 „Los!“ (sonst nach 7 Sekunden). Haben beide
  geantwortet, bleibt die Frage stehen und die Zeit läuft weiter: Die Lösung kommt, sobald beide
  „Weiter“ tippen oder die Zeit um ist. Nach jeder Auflösung wieder „Weiter“ (sonst automatisch nach
  8 Sekunden). Pro Spiel 2× Liebe & Sex,
  2× Körper & Klo und 3 Fragen aus verschiedenen anderen Themen (Peinlich!, Party & Alkohol,
  Umfragen, Essen & Trinken, Kurioses & Rekorde). Die Fragen stehen codiert am Ende von
  `supabase/setup.sql` (Base64-JSON), damit man die Antworten nicht aus Versehen liest.
- Hüpf-Rennen: beide hüpfen gleichzeitig auf derselben Zufallsstrecke nach oben (jedes Rennen neu).
  Gesteuert wird, indem man die linke oder rechte Bildschirmhälfte gedrückt hält; wer rechts
  rausspringt, kommt links wieder rein. Der Gegner ist halb durchsichtig zu sehen, dazu ein Balken.
  5 Fahnen: wer runterfällt, macht an der letzten Fahne weiter. Auf der Strecke gibt es Federn,
  brüchige Plattformen (halten einen Sprung) und bewegliche Plattformen. Die leuchtenden
  Schatztruhen enthalten Störaktionen gegen den Gegner (Einfrieren 2 s, Tintenklecks 3 s,
  links/rechts vertauscht 4 s, schwer = nur ⅔ so hoch 4 s) oder ein Schild, das die nächste
  Störaktion abwehrt. Neu: 🌬️ Windstoß (weht den Gegner 3 s zur Seite), 🔦 Licht aus (3 s alles
  schwarz bis auf einen Lichtkreis um die eigene Figur), 💣 Falltür (die nächste Plattform des Gegners bricht weg) und 🚀 Mini-Jetpack (ein
  Stück nach oben, etwa so hoch wie eine Feder). Etwa jede 5. Störaktion ist ein Eigentor und trifft
  einen selbst (das Schild fängt auch das ab). Etwa jede 4. Feder ist eine Falle und bricht, dazu
  gibt es pro Rennen etwa 3 morsche Plattformen, die normal aussehen, aber beim ersten Sprung
  wegbrechen; beides wächst nach 5 Sekunden nach. Beide haben dieselben Fallen an denselben Stellen.
  Wer mehr als einen Fahnen-Abschnitt hinten liegt, bekommt alle 10 Sekunden einen Booster ⚡
  (3 höhere, schnellere Sprünge). Wer zuerst im Ziel ist, gewinnt; unentschieden nur bei genau
  gleicher Zeit auf die Zehntelsekunde (61,3 s und 61,3 s – bei 61,3 s gegen 61,4 s gewinnt der
  Schnellere); nach 3 Minuten ohne Ziel = unentschieden.
  Im Spielregeln-Tab kann man alleine üben (zählt nicht).
- Nicklas sucht: beide verstecken sich live auf derselben Zufallskarte (Strand bei Nacht, 11 × 15
  Kästchen, Strandkörbe, Bierkisten, Dünengras) vor Nicklas 👀 mit einem Lichtkegel (etwa 5 Kästchen
  weit, 70° breit). Gelaufen wird mit dem Steuerkreuz Kästchen für Kästchen (gedrückt halten =
  weiterlaufen). Hindernisse blockieren alle und halten das Licht auf. Beide starten am selben Platz;
  Nicklas läuft eine feste Zufallsrunde (bei beiden gleich), bleibt stehen, schaut sich um und dreht
  sich manchmal blitzschnell um. Ab 0:20 wird Nicklas alle 10 Sekunden ein Stück schneller und dreht
  sich öfter um, bis doppelt so schnell (ab 2:50; oben neben der Uhr steht das Tempo, z. B. „⚡ 1,5×“;
  der Kegel bleibt gleich, die Figuren sind immer schneller). Alle 10 Sekunden blinken 2–3 Hindernisse 3 Sekunden lang und verschwinden,
  mindestens 10 bleiben. Die Gegner sehen sich halb durchsichtig. Truhen: 4 am Anfang, dann alle
  15 Sekunden eine (höchstens 6), wer zuerst da ist: 👟 Turbo 3 s, 👻 Tarnkappe 4 s (endet sie im
  Kegel = entdeckt), 🧊 Einfrieren 2 s, 🔀 Pfeile vertauscht 4 s, 🌫️ Nebel 3 s (gegen den Gegner)
  und 🔦 Rampenlicht (3 s lang schützt ein Drittel der Hindernisse keinen – bei beiden). Wer zuerst
  entdeckt wird, verliert; dieselbe Zehntelsekunde oder 3 Minuten ohne Entdeckung = unentschieden.
  Am Ende laufen die letzten 3 Sekunden in Zeitlupe noch mal ab. Alleine üben geht auch hier.
- Statistiken zählen nur Wertungsspiele (Profil, direkter Vergleich, Rekorde, Dauerbrenner,
  Season-Rückblick) – keine Freundschaftsspiele und kein Üben. Unter „Letzte Spiele“ stehen
  Freundschaftsspiele trotzdem, mit dem Hinweis „Freundschaft“.
- Rekorde (Spielregeln → Spiel): 4 gewinnt = Sieg mit den wenigsten Steinen, Schiffe versenken = Sieg
  mit den wenigsten Schüssen, Quiz = die meisten richtigen Antworten (bei 7 von 7: wer das öfter
  geschafft hat, z. B. „7 von 7 · 2×“), Hüpf-Rennen = Bestzeit, Nicklas sucht = längstes Versteck
  (bei einem echten Sieg, z. B. „2:41 min“). Wer den Hauptrekord hält, ist King 👑
  des Spiels (auch auf der Übersicht im Spielregeln-Tab). Dazu Längste Siegesserie und Dauerbrenner.

## Seasons
- Season 0 ist die Beta. Mit dem Start von Season 1 fangen alle bei 0 an (Season-Tabelle, ewige
  Tabelle, Bier). Der Beta-Endstand kommt ohne Pokale ins Archiv; gekaufte Emojis bleiben.
- Eine Season endet um Mitternacht (Berlin) nach dem gewählten letzten Tag. Dann gibt es die
  Siegerehrung und einen Rückblick. Platz 1–3 (mit mindestens 1 Punkt) bekommen Pokale fürs Profil
  und +5 / +3 / +1 Bier, dazu +15 / +10 / +5 Extrapunkte in der ewigen Tabelle (dort mit 🏆+15 usw.
  markiert); gleiche Punkte = gleicher Platz. Der Champion (Punkte, dann mehr Siege,
  dann weniger Spiele) trägt die Krone 👑 bis zur nächsten Siegerehrung und bekommt das Sieger-Emoji.
- Zwischen zwei Seasons zählen Spiele nur für die ewige Tabelle und fürs Bier.

## Bier und Emojis
- Bezahlt wird im Shop mit Bier (in der Datenbank heißt es weiter `tokens` / `token_ledger`).
- 3 Bier Willkommensgeschenk (mit Pop-up bei der Anmeldung), +1 für je 5 Siege, +1 für je 10 Niederlagen,
  Siegesserie: 3 am Stück +2, 6 +4, 9 +8, 12 +16, danach alle 3 Siege +16 (alles nur Wertungsspiele;
  Serien-Bier von vor dieser Regel bleibt, wie es war), dazu die Season-Plätze.
- In etwa jedem 2. Spiel steckt eine Bierflasche (+1 Bier, pro Spiel nur eine, auch in
  Freundschaftsspielen, beim Üben nicht): 4 gewinnt sichtbar in der oberen Hälfte (wessen Stein dort
  landet), Schiffe versenken versteckt im selben Feld auf beiden Meeren, immer auf Wasser und
  möglichst nicht neben einem Schiff (wer es zuerst beschießt; findet sie keiner, zeigt das Spielfeld
  am Ende, wo sie lag),
  Quiz eine 🍺-Frage (wer richtig antwortet, bei beiden der Schnellere), Hüpf-Rennen an einer
  kniffligen Stelle der Strecke, Nicklas sucht nach 20–40 Sekunden 2–3 Kästchen hinter Nicklas.
  Beide sehen ein Pop-up, wer sie hat.
- Boni gibt es nur in Wertungsspielen (in Freundschaftsspielen nur die Bierflasche).
  🍻 Sixpack = +6 Bier, groß auf beiden Handys mit Bierregen. Weiße Weste, Ohne Absturz und Marathon
  gibt es zum Sixpack dazu; im Quiz und bei 4 gewinnt gibt es nur das Sixpack (nicht noch +1):
  Quiz (für beide, egal wer gewinnt, wenn alle 7 Fragen gespielt wurden) 4–6 richtig +1, 7 richtig
  Sixpack · Schiffe versenken: nur 1 eigenes Schiff verloren +1, 🚢 Weiße Weste (keins verloren) +2,
  dazu Sixpack, wenn die eigenen Schiffe kein einziges Mal getroffen wurden (zusammen +8) ·
  4 gewinnt: 🔴 Blitzsieg mit 7–8 eigenen Steinen +1, höchstens 6 Steine Sixpack · Hüpf-Rennen:
  🦘 Ohne Absturz +1, dazu Sixpack, wenn auch keine Truhe benutzt wurde (zusammen +7) ·
  Nicklas sucht: 🏃 Marathon (nach mehr als 2 Minuten gewonnen) +1, dazu Sixpack, wenn keine Truhe
  geöffnet wurde (zusammen +7) · 👑 Königsmörder (gegen die Nummer 1 der Season-Tabelle) +1 · Rekord
  gebrochen +3 (außer Dauerbrenner; der allererste Rekord zählt nicht). Außer beim Quiz gibt es die
  Boni nur bei einem echten Sieg (nicht, wenn der andere aufgibt oder weggeht).
- Emojis kauft man einmal und hat sie für immer. Season-Emojis gibt es nur in ihrer Season.
- Im Spiel: 3 Emojis pro Spiel, 1 mit der Einladung, 1 auf dem Ergebnis-Bildschirm. Je teurer,
  desto größer; ab 5 Bier mit Emoji-Regen; ab 10 Bier (und die Sieger-Emojis) springt es aus einer
  goldenen Schatztruhe, im Shop schimmern diese Emojis golden.
- Im Shop ist jeder Bereich nach Preis sortiert (bei gleichem Preis das ältere zuerst).

## Kopfzeile, Profil und Ankündigung
- Säbel oben links: einmal tippen = zur Lobby (in der Lobby nach oben), zweimal schnell = die
  Sansibar-Säbel springen groß in die Mitte und kreuzen sich. Bier oben rechts: antippen = Shop.
- Jeder kann Name, Emoji und Farbe jederzeit ändern (Menü → Profil ändern); jeder Name, jedes Emoji
  und jede Farbe gibt es nur einmal. Nach einem Namens- oder Emoji-Wechsel steht einen Tag lang in der
  Lobby, wie man vorher hieß.
- Eine neue Ankündigung des Admins springt bei jedem einmal groß auf (wer gerade spielt: nach dem
  Spiel) und steht danach als Streifen in der Lobby.
