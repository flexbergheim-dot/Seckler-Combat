# Seckler Combat

Minispiele für Kollegen, live 1 gegen 1, mit ewiger Tabelle.

## Aufbau
- `index.html`, `css/`, `js/`: die App (läuft über GitHub Pages)
- `js/config.js`: Supabase-Verbindung, Farben, Spieleliste
- `supabase/setup.sql`: Datenbank – einmal im Supabase SQL Editor ausführen

## Regeln
- Sieg 3 · Unentschieden 1 · Niederlage 0
- Max. 3 Wertungsspiele am Stück gegen denselben Gegner. Danach Freundschaftsspiel,
  bis einer von beiden gegen jemand anderen gespielt hat.
- 20 Sekunden pro Zug (sonst zufälliger Zug), wer länger als 60 Sekunden weg ist, verliert.
- Schiffe versenken: 8×8 Felder, Flotte 4-3-3-2-2, 1 Feld Abstand, Treffer = nochmal schießen,
  60 Sekunden zum Setzen (danach setzt die App den Rest zufällig).
- Quiz-Duell: 7 Fragen, beide gleichzeitig, je 15 Sekunden, 4 Antworten. Mehr richtige Antworten
  gewinnt, Gleichstand = unentschieden. Pro Spiel 2× Liebe & Sex, 2× Körper & Klo und 3 Fragen aus
  verschiedenen anderen Themen (Peinlich!, Party & Alkohol, Umfragen, Essen & Trinken, Kurioses &
  Rekorde). Die Fragen stehen codiert am Ende von `supabase/setup.sql` (Base64-JSON), damit man die
  Antworten nicht aus Versehen liest.
- Hüpf-Rennen: beide hüpfen gleichzeitig auf derselben Zufallsstrecke nach oben (jedes Rennen neu).
  Gesteuert wird, indem man die linke oder rechte Bildschirmhälfte gedrückt hält; wer rechts
  rausspringt, kommt links wieder rein. Der Gegner ist halb durchsichtig zu sehen, dazu ein Balken.
  5 Fahnen: wer runterfällt, macht an der letzten Fahne weiter. Auf der Strecke gibt es Federn,
  brüchige Plattformen (halten einen Sprung) und bewegliche Plattformen. Die ?-Symbole enthalten
  Störaktionen gegen den Gegner (Einfrieren 2 s, Tintenklecks 3 s, links/rechts vertauscht 4 s,
  schwer = nur ⅔ so hoch 4 s) oder ein Schild, das die nächste Störaktion abwehrt. Wer mehr als einen
  Fahnen-Abschnitt hinten liegt, bekommt alle 10 Sekunden einen Booster (3 höhere, schnellere Sprünge).
  Wer zuerst im Ziel ist, gewinnt; weniger als 0,5 Sekunden Abstand = unentschieden;
  nach 3 Minuten ohne Ziel = unentschieden. Strecke und Physik: `js/jump-engine.js`.
