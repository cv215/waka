// What is checked each round, from Cloudflare's network: the API with its database, and the site itself.
// Only reads; nothing is sent to the server but these two requests. A redirection is followed (a future www or
// language page is not an outage); only the final answer counts.

export const CIBLES = [
  { nom: "la base de données", url: "https://ouimoon.com/api/v1/health/database", attendu: (texte) => /"UP"/.test(texte) },
  { nom: "le site", url: "https://ouimoon.com/", attendu: (texte) => texte.length > 0 },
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
      if (reponse.status !== 200) return { nom: cible.nom, detail: `réponse ${reponse.status}` };
      if (!cible.attendu(texte)) return { nom: cible.nom, detail: "réponse inattendue" };
      return null;
    } catch (erreur) {
      const delai = erreur?.name === "TimeoutError" || erreur?.name === "AbortError";
      return { nom: cible.nom, detail: delai ? `aucune réponse en ${DELAI_MS / 1000} secondes` : "injoignable" };
    }
  }));
  return resultats.filter(Boolean);
}
