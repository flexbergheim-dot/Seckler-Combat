// Kollegen einladen: QR-Code zum Abscannen und Link zum Teilen
import { h, modal, toast } from './ui.js';
import { APP_URL } from './config.js';

// QR-Code für APP_URL (fest erzeugt – ändert sich die Adresse der App, muss er neu erzeugt werden)
const QR_SVG = '<svg viewBox="0 0 41 41" shape-rendering="crispEdges" role="img" aria-label="QR-Code zur App"><rect width="41" height="41" fill="#fff"/><path fill="#000" d="M4 4h7v1h-7zM12 4h2v1h-2zM17 4h1v1h-1zM21 4h2v1h-2zM26 4h1v1h-1zM30 4h7v1h-7zM4 5h1v1h-1zM10 5h1v1h-1zM12 5h1v1h-1zM15 5h4v1h-4zM22 5h2v1h-2zM25 5h2v1h-2zM28 5h1v1h-1zM30 5h1v1h-1zM36 5h1v1h-1zM4 6h1v1h-1zM6 6h3v1h-3zM10 6h1v1h-1zM12 6h9v1h-9zM23 6h3v1h-3zM27 6h2v1h-2zM30 6h1v1h-1zM32 6h3v1h-3zM36 6h1v1h-1zM4 7h1v1h-1zM6 7h3v1h-3zM10 7h1v1h-1zM14 7h2v1h-2zM18 7h3v1h-3zM22 7h4v1h-4zM28 7h1v1h-1zM30 7h1v1h-1zM32 7h3v1h-3zM36 7h1v1h-1zM4 8h1v1h-1zM6 8h3v1h-3zM10 8h1v1h-1zM12 8h1v1h-1zM15 8h1v1h-1zM19 8h3v1h-3zM25 8h1v1h-1zM30 8h1v1h-1zM32 8h3v1h-3zM36 8h1v1h-1zM4 9h1v1h-1zM10 9h1v1h-1zM13 9h1v1h-1zM15 9h1v1h-1zM18 9h4v1h-4zM23 9h1v1h-1zM27 9h1v1h-1zM30 9h1v1h-1zM36 9h1v1h-1zM4 10h7v1h-7zM12 10h1v1h-1zM14 10h1v1h-1zM16 10h1v1h-1zM18 10h1v1h-1zM20 10h1v1h-1zM22 10h1v1h-1zM24 10h1v1h-1zM26 10h1v1h-1zM28 10h1v1h-1zM30 10h7v1h-7zM14 11h4v1h-4zM19 11h2v1h-2zM22 11h1v1h-1zM26 11h3v1h-3zM4 12h1v1h-1zM7 12h6v1h-6zM14 12h1v1h-1zM16 12h1v1h-1zM18 12h1v1h-1zM20 12h2v1h-2zM28 12h2v1h-2zM32 12h1v1h-1zM34 12h3v1h-3zM6 13h2v1h-2zM9 13h1v1h-1zM13 13h1v1h-1zM15 13h1v1h-1zM17 13h3v1h-3zM21 13h5v1h-5zM27 13h1v1h-1zM32 13h3v1h-3zM7 14h1v1h-1zM9 14h2v1h-2zM12 14h1v1h-1zM14 14h2v1h-2zM17 14h1v1h-1zM19 14h1v1h-1zM25 14h4v1h-4zM32 14h5v1h-5zM7 15h2v1h-2zM14 15h2v1h-2zM17 15h1v1h-1zM22 15h1v1h-1zM24 15h1v1h-1zM27 15h5v1h-5zM34 15h2v1h-2zM4 16h1v1h-1zM8 16h5v1h-5zM16 16h2v1h-2zM19 16h1v1h-1zM21 16h1v1h-1zM24 16h1v1h-1zM28 16h1v1h-1zM30 16h2v1h-2zM35 16h1v1h-1zM5 17h1v1h-1zM7 17h2v1h-2zM11 17h2v1h-2zM14 17h1v1h-1zM18 17h1v1h-1zM21 17h4v1h-4zM29 17h1v1h-1zM31 17h1v1h-1zM33 17h1v1h-1zM5 18h1v1h-1zM8 18h1v1h-1zM10 18h1v1h-1zM12 18h1v1h-1zM16 18h4v1h-4zM21 18h1v1h-1zM23 18h1v1h-1zM26 18h1v1h-1zM30 18h1v1h-1zM33 18h1v1h-1zM12 19h1v1h-1zM16 19h1v1h-1zM18 19h1v1h-1zM20 19h1v1h-1zM24 19h1v1h-1zM26 19h1v1h-1zM29 19h1v1h-1zM32 19h1v1h-1zM34 19h1v1h-1zM36 19h1v1h-1zM4 20h1v1h-1zM7 20h2v1h-2zM10 20h2v1h-2zM16 20h1v1h-1zM18 20h3v1h-3zM24 20h1v1h-1zM26 20h1v1h-1zM29 20h5v1h-5zM5 21h1v1h-1zM9 21h1v1h-1zM11 21h2v1h-2zM14 21h1v1h-1zM17 21h3v1h-3zM21 21h1v1h-1zM23 21h2v1h-2zM26 21h1v1h-1zM30 21h1v1h-1zM32 21h1v1h-1zM34 21h1v1h-1zM36 21h1v1h-1zM4 22h1v1h-1zM6 22h1v1h-1zM9 22h2v1h-2zM16 22h1v1h-1zM18 22h2v1h-2zM21 22h3v1h-3zM26 22h2v1h-2zM31 22h1v1h-1zM33 22h2v1h-2zM36 22h1v1h-1zM12 23h1v1h-1zM14 23h2v1h-2zM17 23h2v1h-2zM23 23h2v1h-2zM29 23h2v1h-2zM32 23h4v1h-4zM5 24h3v1h-3zM9 24h5v1h-5zM16 24h1v1h-1zM18 24h1v1h-1zM20 24h1v1h-1zM22 24h1v1h-1zM28 24h1v1h-1zM31 24h1v1h-1zM33 24h1v1h-1zM36 24h1v1h-1zM4 25h1v1h-1zM8 25h2v1h-2zM12 25h1v1h-1zM15 25h1v1h-1zM17 25h2v1h-2zM24 25h1v1h-1zM26 25h3v1h-3zM31 25h3v1h-3zM4 26h1v1h-1zM6 26h1v1h-1zM9 26h4v1h-4zM16 26h3v1h-3zM21 26h1v1h-1zM26 26h5v1h-5zM35 26h2v1h-2zM4 27h1v1h-1zM9 27h1v1h-1zM11 27h1v1h-1zM14 27h1v1h-1zM17 27h3v1h-3zM21 27h4v1h-4zM28 27h1v1h-1zM30 27h3v1h-3zM34 27h1v1h-1zM36 27h1v1h-1zM4 28h2v1h-2zM7 28h2v1h-2zM10 28h4v1h-4zM15 28h2v1h-2zM20 28h1v1h-1zM22 28h1v1h-1zM24 28h1v1h-1zM27 28h6v1h-6zM34 28h3v1h-3zM12 29h4v1h-4zM19 29h4v1h-4zM28 29h1v1h-1zM32 29h1v1h-1zM34 29h2v1h-2zM4 30h7v1h-7zM12 30h1v1h-1zM17 30h3v1h-3zM21 30h1v1h-1zM23 30h6v1h-6zM30 30h1v1h-1zM32 30h1v1h-1zM34 30h2v1h-2zM4 31h1v1h-1zM10 31h1v1h-1zM12 31h2v1h-2zM16 31h1v1h-1zM19 31h1v1h-1zM21 31h2v1h-2zM27 31h2v1h-2zM32 31h3v1h-3zM4 32h1v1h-1zM6 32h3v1h-3zM10 32h1v1h-1zM12 32h1v1h-1zM16 32h1v1h-1zM19 32h3v1h-3zM24 32h1v1h-1zM26 32h7v1h-7zM36 32h1v1h-1zM4 33h1v1h-1zM6 33h3v1h-3zM10 33h1v1h-1zM12 33h3v1h-3zM17 33h1v1h-1zM20 33h1v1h-1zM22 33h2v1h-2zM25 33h1v1h-1zM27 33h3v1h-3zM31 33h1v1h-1zM33 33h4v1h-4zM4 34h1v1h-1zM6 34h3v1h-3zM10 34h1v1h-1zM15 34h3v1h-3zM19 34h1v1h-1zM23 34h4v1h-4zM29 34h1v1h-1zM31 34h2v1h-2zM35 34h2v1h-2zM4 35h1v1h-1zM10 35h1v1h-1zM13 35h1v1h-1zM22 35h2v1h-2zM27 35h1v1h-1zM30 35h7v1h-7zM4 36h7v1h-7zM12 36h1v1h-1zM14 36h1v1h-1zM17 36h5v1h-5zM23 36h1v1h-1zM27 36h2v1h-2zM31 36h2v1h-2z"/></svg>';

export function openInvite() {
  const close = modal(h('div', { class: 'invite' },
    h('h3', { class: 'center' }, 'Kollegen einladen'),
    h('p', { class: 'muted center small' }, 'Mit der Handy-Kamera scannen'),
    h('div', { class: 'qr', html: QR_SVG }),
    h('p', { class: 'invite-link' }, APP_URL),
    h('div', { class: 'btn-row' },
      h('button', { class: 'btn', onclick: shareLink }, 'Link teilen'),
      h('button', { class: 'btn ghost', onclick: () => close() }, 'Schließen')),
  ));
}

// Teilen-Menü des Handys (WhatsApp, Nachrichten …); wo es das nicht gibt: Link kopieren
async function shareLink() {
  if (navigator.share) {
    try {
      await navigator.share({ title: 'Seckler Combat', url: APP_URL });
      return;
    } catch (e) {
      if (e && e.name === 'AbortError') return; // selbst abgebrochen
    }
  }
  try {
    await navigator.clipboard.writeText(APP_URL);
    toast('Link kopiert.');
  } catch {
    toast('Bitte den Link oben gedrückt halten und kopieren.');
  }
}
