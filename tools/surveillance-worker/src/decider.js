// Founder, 19 December 2026 (« Les 4 corrections »): somebody outside the server tells him when ouimoon.com stops
// answering, and again when it comes back. The audit found the outage of 8 December had lasted 13 hours unseen.
// Pure decisions, without any network: what the watch remembers and the message to send, if any.

export const CONFIRMATIONS = 2; // two failed rounds in a row (each with its own second try) before telling anybody
export const RAPPEL_MS = 3 * 3600_000; // a reminder every three hours while it lasts
const SEMAINE_MS = 7 * 24 * 3600_000;

/**
 * @param etat what was kept from the previous round (undefined the first time)
 * @param resultat { ok: boolean, problemes: [{ nom, detail }] } of this round
 * @param maintenant milliseconds since 1970
 * @returns { etat, message: { genre, sujet, texte } | null }
 */
export function decider(etat, resultat, maintenant) {
  const suivant = {
    enPlace: etat?.enPlace ?? false,
    panne: etat?.panne ?? null,
    semaine: etat?.semaine ?? { debut: maintenant, verifications: 0, echecs: 0 },
  };
  suivant.semaine = { ...suivant.semaine, verifications: suivant.semaine.verifications + 1, echecs: suivant.semaine.echecs + (resultat.ok ? 0 : 1) };

  if (resultat.ok) {
    const panne = suivant.panne;
    suivant.panne = null;
    if (panne?.annoncee) return { etat: suivant, message: retour(panne, maintenant) };
    if (!suivant.enPlace) { suivant.enPlace = true; return { etat: suivant, message: enPlace(maintenant) }; }
    if (maintenant - suivant.semaine.debut >= SEMAINE_MS && lundiMatin(maintenant)) {
      const message = bilan(suivant.semaine);
      suivant.semaine = { debut: maintenant, verifications: 0, echecs: 0 };
      return { etat: suivant, message };
    }
    return { etat: suivant, message: null };
  }

  const panne = suivant.panne
    ? { ...suivant.panne, echecs: suivant.panne.echecs + 1, problemes: resultat.problemes }
    : { depuis: maintenant, echecs: 1, annoncee: false, dernierMessage: null, problemes: resultat.problemes };
  suivant.panne = panne;
  if (!panne.annoncee && panne.echecs >= CONFIRMATIONS) {
    panne.annoncee = true; panne.dernierMessage = maintenant;
    return { etat: suivant, message: alerte(panne) };
  }
  if (panne.annoncee && maintenant - panne.dernierMessage >= RAPPEL_MS) {
    panne.dernierMessage = maintenant;
    return { etat: suivant, message: rappel(panne, maintenant) };
  }
  return { etat: suivant, message: null };
}

/** The message could not leave: nothing is counted as told, and the next round tries again. */
export function nonEnvoye(etatAvant, etatApres, genre) {
  switch (genre) {
    case "en-place": return { ...etatApres, enPlace: false };
    case "alerte": return { ...etatApres, panne: { ...etatApres.panne, annoncee: false, dernierMessage: null, echecs: CONFIRMATIONS - 1 } };
    case "rappel": return { ...etatApres, panne: { ...etatApres.panne, dernierMessage: etatAvant.panne.dernierMessage } };
    case "retour": return { ...etatApres, panne: { ...etatAvant.panne } };
    case "bilan": return { ...etatApres, semaine: etatAvant.semaine };
    default: return etatApres;
  }
}

function alerte(panne) {
  if (moteurSeul(panne)) return alerteMoteur(panne);
  return {
    genre: "alerte",
    sujet: "Ouimoon ne répond plus",
    texte: [
      "Bonjour,",
      "",
      `ouimoon.com ne répond plus depuis ${heure(panne.depuis)}.`,
      "",
      "Ce qui ne marche pas :",
      ...panne.problemes.map((p) => `- ${p.nom} : ${p.detail}`),
      "",
      "Les clients et les chauffeurs ne peuvent sans doute plus commander ni conduire.",
      "Que faire : ouvrir l’assistant de développement et écrire « ouimoon.com ne répond plus ».",
      "",
      "Un message partira quand le site répondra de nouveau, et un rappel toutes les 3 heures tant que la panne dure.",
      ...signature(),
    ].join("\n"),
  };
}

// Founder, 20 December 2026 (« Notre moteur »): the site answers but our route engine is silent while a public is on the
// Ouimoon map: prices and routes of that map no longer work. Its own words, and the button that repairs it.
function moteurSeul(panne) { return panne.problemes.length > 0 && panne.problemes.every((p) => p.moteur); }

function alerteMoteur(panne) {
  return {
    genre: "alerte",
    sujet: "Notre moteur de routes ne répond pas",
    texte: [
      "Bonjour,",
      "",
      `Notre moteur de routes ne répond plus depuis ${heure(panne.depuis)}, alors qu'un public est sur la carte Ouimoon.`,
      "",
      "Ce qui ne marche pas :",
      ...panne.problemes.map((p) => `- ${p.nom} : ${p.detail}`),
      "",
      "Les clients ou les chauffeurs sur la carte Ouimoon ne peuvent sans doute plus avoir de prix ni de trajet.",
      "Que faire tout de suite : dans l'administration, section « Cartes », remettre la carte Google pour ce public.",
      "Puis ouvrir l’assistant de développement et écrire « notre moteur de routes ne répond pas ».",
      "",
      "Un message partira quand tout répondra de nouveau, et un rappel toutes les 3 heures tant que la panne dure.",
      ...signature(),
    ].join("\n"),
  };
}

function rappel(panne, maintenant) {
  return {
    genre: "rappel",
    sujet: moteurSeul(panne) ? `Notre moteur de routes ne répond toujours pas (${duree(maintenant - panne.depuis)})`
      : `Ouimoon est toujours en panne (${duree(maintenant - panne.depuis)})`,
    texte: [
      "Bonjour,",
      "",
      `ouimoon.com ne répond toujours pas, depuis ${heure(panne.depuis)} (${duree(maintenant - panne.depuis)}).`,
      "",
      "Ce qui ne marche pas :",
      ...panne.problemes.map((p) => `- ${p.nom} : ${p.detail}`),
      ...signature(),
    ].join("\n"),
  };
}

function retour(panne, maintenant) {
  return {
    genre: "retour",
    sujet: "Ouimoon répond de nouveau",
    texte: [
      "Bonjour,",
      "",
      `ouimoon.com répond de nouveau depuis ${heure(maintenant)}. La panne a duré ${duree(maintenant - panne.depuis)}.`,
      "Les courses en cours pendant la panne sont à regarder dans l'administration.",
      ...signature(),
    ].join("\n"),
  };
}

function enPlace(maintenant) {
  return {
    genre: "en-place",
    sujet: "La surveillance d'Ouimoon est en place",
    texte: [
      "Bonjour,",
      "",
      `Depuis ${heure(maintenant)}, ouimoon.com est vérifié toutes les 5 minutes depuis l'extérieur du serveur.`,
      "Vous recevrez un message si le site ou sa base de données ne répondent plus pendant deux vérifications de suite, puis un autre quand tout répond de nouveau.",
      "Chaque lundi matin, un court bilan de la semaine dira que la surveillance marche toujours.",
      ...signature(),
    ].join("\n"),
  };
}

function bilan(semaine) {
  const part = semaine.verifications ? ((semaine.verifications - semaine.echecs) / semaine.verifications) * 100 : 100;
  return {
    genre: "bilan",
    sujet: `Ouimoon cette semaine : ${pourcent(part)} du temps en ligne`,
    texte: [
      "Bonjour,",
      "",
      `Depuis ${jour(semaine.debut)}, ouimoon.com a répondu à ${nombre(semaine.verifications - semaine.echecs)} vérifications sur ${nombre(semaine.verifications)} (${pourcent(part)}).`,
      "La surveillance marche : ce message en est la preuve.",
      ...signature(),
    ].join("\n"),
  };
}

const signature = () => ["", "La surveillance d'Ouimoon"];

function parties(ms, zone) {
  const f = new Intl.DateTimeFormat("fr-FR", { timeZone: zone, weekday: "long", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit", hourCycle: "h23" });
  return Object.fromEntries(f.formatToParts(new Date(ms)).map((p) => [p.type, p.value]));
}
export function heure(ms) {
  const paris = parties(ms, "Europe/Paris"), douala = parties(ms, "Africa/Douala");
  return `${paris.hour} h ${paris.minute} le ${paris.weekday} ${paris.day} ${paris.month}, heure de Paris (${douala.hour} h ${douala.minute} à Douala)`;
}
function jour(ms) { const p = parties(ms, "Europe/Paris"); return `le ${p.weekday} ${p.day} ${p.month}`; }
function lundiMatin(ms) { const p = parties(ms, "Europe/Paris"); return p.weekday === "lundi" && Number(p.hour) >= 8; }
export function duree(ms) {
  const minutes = Math.max(1, Math.round(ms / 60_000));
  if (minutes < 60) return `${minutes} min`;
  const heures = Math.floor(minutes / 60), reste = minutes % 60;
  if (heures < 24) return reste ? `${heures} h ${String(reste).padStart(2, "0")}` : `${heures} h`;
  const jours = Math.floor(heures / 24), h = heures % 24;
  return h ? `${jours} j ${h} h` : `${jours} j`;
}
function nombre(n) { return new Intl.NumberFormat("fr-FR").format(n).replace(/ | /g, " "); }
function pourcent(p) { return `${(Math.floor(p * 100) / 100).toLocaleString("fr-FR", { maximumFractionDigits: 2 })} %`; }
