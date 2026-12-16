# Seckler Combat

Minispiele für Kollegen, live 1 gegen 1, mit Seasons, Tabelle, Tokens und Emoji-Shop.

## Aufbau
- `index.html`, `css/`, `js/`: die App (läuft über GitHub Pages)
- `supabase/setup.sql`: Datenbank – im Supabase SQL Editor komplett ausführen (auch für Updates;
  das Skript kann beliebig oft laufen und behält alle Daten)
- `js/config.js`: Supabase-Verbindung, Namensfarben, Season-Farben, Spieleliste, Emoji-Limits
- `js/core.js`: gemeinsamer Zustand und Daten-Laden (Spieler, Seasons, Tokens, Shop)
- `js/app.js`: Start, Anmeldung, Tabs (Lobby · Tabelle · Spielregeln · Shop), Menü, Herausforderungen
- `js/match.js`: Spielrahmen (Verbindung, Ergebnis, Emojis im Spiel); die Spiele selbst in
  `connect4.js`, `battleship.js`, `quiz.js`, `jump.js` (+ `jump-engine.js`)
- `js/profile.js`, `js/table.js`, `js/shop.js`, `js/admin.js`: Profil, Tabelle/Seasons, Shop, Admin
- `js/rules-data.js`: alle Regel-Texte, Tutorial-Schritte und Rekorde (nur Text, leicht zu ändern)
- `js/rules.js`, `js/tutorial-art.js`: Spielregeln-Tab, Tutorials und ihre Bilder
- `js/practice.js`: Hüpf-Rennen alleine üben (zählt nicht)
- `js/emojis.js`: großes Emoji in der Mitte, Emoji-Regen, Emoji-Auswahl
- `js/brand.js`: Sansibar-Grafiken – Säbel, Schriftzug, die eigenen Emojis ⚔️ (Säbel) und 🏴‍☠️ (Flagge)
  und die kleinen Verstecke in den Spielen; `icons/`: App-Symbole

## Später ändern
- Emojis im Shop hinzufügen, rausnehmen, Preise ändern: in der App unter Menü → Admin → Shop verwalten
- Season starten (Name, Motto, Farbe, letzter Tag, 3 Season-Emojis, Sieger-Emoji): Menü → Admin
- Regeln und Tutorials: `js/rules-data.js`
- 3er-Regel (Anzahl, Uhrzeit für den neuen Tag): `private.pair_limit()` und `private.pair_reset_hour()`
  in `supabase/setup.sql`, dazu den Regeltext in `js/rules-data.js`
- Tabs: Liste `TABS` oben in `js/app.js`
- Aussehen: `css/style.css` (Farben ganz oben)
- Eigene Emojis (welches Zeichen durch welches Bild ersetzt wird): Liste `CUSTOM_EMOJIS` in `js/brand.js`
- Kleines Geheimnis: `eggTap` in `js/app.js` und `public.easter_egg` in `supabase/setup.sql`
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
- Quiz-Duell: 7 Fragen, beide gleichzeitig, je 15 Sekunden, 4 Antworten. Mehr richtige Antworten
  gewinnt, Gleichstand = unentschieden. Vor Frage 1 „Los!“, nach jeder Auflösung „Weiter“: tippen
  beide, geht es sofort weiter, sonst automatisch nach 7 bzw. 8 Sekunden. Pro Spiel 2× Liebe & Sex,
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
  Störaktion abwehrt. Wer mehr als einen Fahnen-Abschnitt hinten liegt, bekommt alle 10 Sekunden
  einen Booster (3 höhere, schnellere Sprünge). Wer zuerst im Ziel ist, gewinnt; weniger als
  0,5 Sekunden Abstand = unentschieden; nach 3 Minuten ohne Ziel = unentschieden.
  Im Spielregeln-Tab kann man alleine üben (zählt nicht).

## Seasons
- Season 0 ist die Beta. Mit dem Start von Season 1 fangen alle bei 0 an (Season-Tabelle, ewige
  Tabelle, Tokens). Der Beta-Endstand kommt ohne Pokale ins Archiv; gekaufte Emojis bleiben.
- Eine Season endet um Mitternacht (Berlin) nach dem gewählten letzten Tag. Dann gibt es die
  Siegerehrung und einen Rückblick. Platz 1–3 (mit mindestens 1 Punkt) bekommen Pokale fürs Profil
  und +5 / +3 / +1 Tokens; gleiche Punkte = gleicher Platz. Der Champion (Punkte, dann mehr Siege,
  dann weniger Spiele) trägt die Krone 👑 bis zur nächsten Siegerehrung und bekommt das Sieger-Emoji.
- Zwischen zwei Seasons zählen Spiele nur für die ewige Tabelle und für Tokens.

## Tokens und Emojis
- 3 Tokens Startgeschenk, +1 für je 5 Siege, +1 für je 3 Siege am Stück, +1 für je 10 Niederlagen
  (nur Wertungsspiele), dazu die Season-Plätze.
- Emojis kauft man einmal und hat sie für immer. Season-Emojis gibt es nur in ihrer Season.
- Im Spiel: 3 Emojis pro Spiel, 1 mit der Einladung, 1 auf dem Ergebnis-Bildschirm. Je teurer,
  desto größer; ab 5 Tokens mit Emoji-Regen.
