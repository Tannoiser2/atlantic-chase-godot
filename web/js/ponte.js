// Ponte fra il gioco (Godot, versione web) e la rete. Godot lo usa con
// JavaScriptBridge.get_interface("AC"); tutto passa come testo JSON.
//
// DUE STANZE, UNA PER GIOCATORE. Le regole comuni del database della ludoteca
// lasciano scrivere il campo "game" di una stanza solo a chi la ospita. Qui i
// due giocatori sono alla pari - gioca chi ha l'Iniziativa, e l'Iniziativa
// passa di mano - quindi ognuno apre la propria stanza, ci scrive il suo
// documento e ascolta quella dell'altro. Chi entra dice la sua stanza a chi
// ha aperto con il proprio posto ("seats"), nel campo "lato".
import { creaRete, nuovoCodice, RADICE, spezza, unisci } from './rete.js';

const coda = [];
const q = new URLSearchParams(location.search);
let rete = null;
let mia = '';        // la stanza che ospito e in cui scrivo
let altra = '';      // la stanza dell'avversario, che ascolto
let stacca = [];
let ultimo = '';     // ultimo documento ricevuto, per non ripeterlo

// Una sola accensione della rete, anche se la chiedono in due nello stesso
// momento (due accessi anonimi insieme creerebbero due identita' diverse).
let accensione = null;
function pronta() {
  if (!accensione) {
    accensione = (async () => {
      const r = creaRete();
      r.onConnessione = (ok) => coda.push({ e: 'connessione', ok });
      await r.init();
      rete = r;
      return r;
    })();
    accensione.catch(() => { accensione = null; });
  }
  return accensione;
}
function staccaTutto() {
  for (const f of stacca) { try { f(); } catch (e) { /* ok */ } }
  stacca = [];
}
async function apriLaMia() {
  let c = '';
  for (let i = 0; i < 30 && !c; i++) {
    const k = nuovoCodice();
    const h = await rete.get(`${RADICE}/${k}/host`);
    if (!h) c = k;
  }
  if (!c) throw new Error('nessun codice libero per la stanza');
  await rete.set(`${RADICE}/${c}/host`, rete.uid);
  await rete.set(`${RADICE}/${c}/created`, Date.now());
  await rete.set(`${RADICE}/${c}/status`, 'aperta');
  return c;
}
function ascolta(stanza) {
  altra = stanza;
  ultimo = '';
  stacca.push(rete.on(`${RADICE}/${stanza}/game`, (v) => {
    const j = unisci(v);
    if (j && j !== ultimo) { ultimo = j; coda.push({ e: 'doc', j }); }
  }));
}
function errore(e) {
  console.error(e);
  coda.push({ e: 'errore', msg: String(e?.message || e) });
}

window.AC = {
  // la stanza che ospito, o '' (serve alle prove e a chi guarda la console)
  codice() { return mia; },
  parametri() { return JSON.stringify(Object.fromEntries(q)); },
  preleva() {
    if (!coda.length) return '[]';
    const s = JSON.stringify(coda);
    coda.length = 0;
    return s;
  },
  // Apre una stanza e aspetta l'avversario.
  async apri() {
    try {
      await pronta();
      staccaTutto();
      mia = await apriLaMia();
      coda.push({ e: 'stanza', codice: mia, uid: rete.uid });
      const arrivo = (k, v) => {
        const stanza = String(v?.lato || '').toUpperCase();
        if (!stanza || stanza === altra) return;
        ascolta(stanza);
        coda.push({ e: 'ospite', nome: v?.name || 'Avversario', stanza });
      };
      stacca.push(rete.onFigli(`${RADICE}/${mia}/seats`, {
        aggiunto: arrivo,
        cambiato: arrivo,
        tolto: () => coda.push({ e: 'uscito' }),
      }));
    } catch (e) { errore(e); }
  },
  // Entra nella stanza di chi ha aperto: apre la propria e gliela dice.
  async entra(codice, nome) {
    try {
      await pronta();
      staccaTutto();
      const c = String(codice || '').trim().toUpperCase();
      const h = await rete.get(`${RADICE}/${c}/host`);
      if (!h) { coda.push({ e: 'errore', msg: 'la stanza ' + c + ' non esiste' }); return; }
      mia = await apriLaMia();
      await rete.set(`${RADICE}/${c}/seats/${rete.uid}`, {
        uid: rete.uid, name: String(nome || 'Avversario').slice(0, 16), lato: mia,
      });
      ascolta(c);
      coda.push({ e: 'dentro', codice: c, mia, uid: rete.uid });
    } catch (e) { errore(e); }
  },
  // Scrive il mio documento nella mia stanza.
  pubblica(j) {
    if (!rete || !mia) return;
    rete.set(`${RADICE}/${mia}/game`, spezza(j)).catch((e) => errore(e));
  },
  chiudi() {
    staccaTutto();
    if (rete && mia) rete.set(`${RADICE}/${mia}/status`, 'chiusa').catch(() => {});
    mia = '';
    altra = '';
  },
  // Chiede un testo (il codice, il nome) con la finestra del browser: cosi'
  // funziona anche la tastiera dell'iPad.
  chiedi(testo, proposta) { try { return window.prompt(testo, proposta || '') || ''; } catch (e) { return ''; } },
  salva(k, v) { try { if (v) localStorage.setItem(k, v); else localStorage.removeItem(k); } catch (e) { /* ok */ } },
  carica(k) { try { return localStorage.getItem(k) || ''; } catch (e) { return ''; } },
};
