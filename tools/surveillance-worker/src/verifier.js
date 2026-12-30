// What is checked each round, from Cloudflare's network: the API with its database, the site itself, and our route engine
// (founder, 20 December 2026: it answers 503 only when a public is on the Ouimoon map and the engine is silent).
// Only reads; nothing is sent to the server but these three requests. A redirection is followed (a future www or
// language page is not an outage); only the final answer counts.

export const CIBLES = [
  { nom: "la base de données", url: "https://ouimoon.com/api/v1/health/database", attendu: (texte) => /"UP"/.test(texte) },
  { nom: "le site", url: "https://ouimoon.com/", attendu: (texte) => texte.length > 0 },
  { nom: "notre moteur de routes (carte Ouimoon)", url: "https://ouimoon.com/api/v1/health/maps", attendu: (texte) => /"ok":true/.test(texte), moteur: true },
];
export const DELAI_MS = 10_000;
export const SECOND_ESSAI_MS = 20_000;

export async function verifier(fetcher = fetch, attendre = (ms) => new Promise((r) => setTimeout(r, ms)), cibles = CIBLES) {
  let problemes = await essai(fetcher, cibles);
  if (problemes.length) {
    await attendre(SECOND_ESSAI_MS); // a short hiccup is not an outage
    problemes = await essai(fetcher, cibles.filter((c) => problemes.some((p) => p.nom === c.nom)));
  }
  return { ok: problemes.length === 0, problemes };
}

async function essai(fetcher, cibles) {
  const resultats = await Promise.all(cibles.map(async (cible) => {
    try {
      const reponse = await fetcher(cible.url, { redirect: "follow", signal: AbortSignal.timeout(DELAI_MS), headers: { "user-agent": "ouimoon-surveillance" } });
      const texte = (await reponse.text()).slice(0, 2000);
      if (reponse.status !== 200) return probleme(cible, `réponse ${reponse.status}`);
      if (!cible.attendu(texte)) return probleme(cible, "réponse inattendue");
      return null;
    } catch (erreur) {
      const delai = erreur?.name === "TimeoutError" || erreur?.name === "AbortError";
      return probleme(cible, delai ? `aucune réponse en ${DELAI_MS / 1000} secondes` : "injoignable");
    }
  }));
  return resultats.filter(Boolean);
}

function probleme(cible, detail) {
  return cible.moteur ? { nom: cible.nom, detail, moteur: true } : { nom: cible.nom, detail };
}
