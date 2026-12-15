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
