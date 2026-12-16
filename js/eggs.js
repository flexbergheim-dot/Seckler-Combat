// Kleine Geheimnisse (stehen absichtlich nirgends in den Spielregeln).
// Bier gibt es pro Geheimnis einmal je Spieler: wer es als Erstes von allen findet 3, als Zweites 2, danach 1.
// Mitgezählt wird in der Datenbank (easter_egg in setup.sql) – die App fragt pro Geheimnis nur einmal nach.
import { S, rpc, setTokens } from './core.js';
import { toast, beerAmount } from './ui.js';

const asked = new Set();

// id: welches Geheimnis. say: eigene Anzeige statt Toast (z. B. im Hüpf-Rennen, nur Text).
// Gibt true zurück, wenn es gerade zum ersten Mal gefunden wurde.
export async function foundEgg(id, { say = null } = {}) {
  if (!S.me || !S.token) return false;
  const key = `${S.me.id}:${id}`;
  if (asked.has(key)) return false;
  asked.add(key);
  try {
    const r = await rpc('easter_egg', { p_token: S.token, p_egg: id });
    if (!r || !r.found) return false;
    setTokens(r.tokens);
    const text = r.rank === 1 ? 'Easter Egg – als Erstes von allen gefunden!'
      : r.rank === 2 ? 'Easter Egg – als Zweites gefunden!'
      : 'Easter Egg gefunden!';
    if (say) say(`🥚 ${text} +${r.amount} Bier`);
    else toast(['🥚 ', text, ' ', beerAmount(r.amount, { sign: true })], 4000);
    return true;
  } catch (e) {
    asked.delete(key);   // keine Verbindung: beim nächsten Mal nochmal fragen
    return false;
  }
}
