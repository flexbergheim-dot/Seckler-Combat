// Verbindung zur Supabase-Datenbank (öffentliche Werte, dürfen im Code stehen)
export const SUPABASE_URL = 'https://zfgqgifenrbhzfaqlkyn.supabase.co';
export const SUPABASE_KEY = 'sb_publishable_LJCP5icNBL-kUxRXl8f8KA_RYdKKUy0';

// Adresse der App (für den QR-Code und zum Teilen)
export const APP_URL = 'https://flexbergheim-dot.github.io/Seckler-Combat/';

// 8 Farbtöne × 3 Helligkeiten – jede Farbe kann nur einmal vergeben werden
export const COLORS = [
  ['Rot',    ['#FFB3B3', '#FF6B6B', '#F03E3E']],
  ['Orange', ['#FFD0A1', '#FFA94D', '#FD7E14']],
  ['Gelb',   ['#FFF3A3', '#FFE066', '#FCC419']],
  ['Grün',   ['#B2F2BB', '#69DB7C', '#40C057']],
  ['Türkis', ['#99E9F2', '#3BC9DB', '#15AABF']],
  ['Blau',   ['#A5D8FF', '#4DABF7', '#339AF0']],
  ['Lila',   ['#D0BFFF', '#B197FC', '#9775FA']],
  ['Pink',   ['#FCC2D7', '#F783AC', '#F06595']],
];

export const GAMES = [
  { id: 'connect4',   name: '4 gewinnt',         icon: '🔴', ready: true },
  { id: 'battleship', name: 'Schiffe versenken', icon: '🚢', ready: true },
  { id: 'quiz',       name: 'Quiz-Duell',        icon: '❓', ready: true },
  { id: 'jump',       name: 'Hüpf-Rennen',       icon: '🦘', ready: true },
  { id: 'hide',       name: 'Nicklas sucht',     icon: '👀', ready: true },
];

export const TURN_SECONDS = 20;
export const AWAY_SECONDS = 60;
export const CHALLENGE_SECONDS = 30;

// Emojis pro Spiel: im Spiel / auf dem Ergebnis-Bildschirm (muss zur Datenbank passen)
export const REACTIONS = { game: 3, result: 1 };

// Akzentfarben für Seasons (der Admin wählt eine beim Start)
export const SEASON_COLORS = [
  ['Rot', '#FF6B6B'], ['Orange', '#FFA94D'], ['Gelb', '#FFE066'], ['Grün', '#69DB7C'],
  ['Türkis', '#3BC9DB'], ['Blau', '#4DABF7'], ['Lila', '#B197FC'], ['Pink', '#F783AC'],
];
