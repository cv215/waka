// Worker Cloudflare « ouimoon-surveillance » (fondateur, 19 décembre 2026 : « Les 4 corrections »).
// Toutes les 5 minutes, il vérifie ouimoon.com depuis l'extérieur du serveur et écrit au fondateur quand le site ne
// répond plus, puis quand il répond de nouveau. Aucune adresse web : il n'accepte aucune demande de l'extérieur.
// L'adresse du fondateur est le secret DESTINATAIRE, mis par tools\installer-surveillance.ps1, jamais dans Git.
import { DurableObject } from "cloudflare:workers";
import { decider, nonEnvoye } from "./decider.js";
import { verifier } from "./verifier.js";

export const EXPEDITEUR = { email: "surveillance@ouimoon.com", name: "Surveillance Ouimoon" };
const ADRESSE = /^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$/;

export default {
  async scheduled(controller, env, ctx) {
    const resultat = await verifier();
    const veille = env.VEILLE.get(env.VEILLE.idFromName("ouimoon.com"));
    await veille.noter(resultat, controller.scheduledTime || Date.now());
  },
};

/** One memory for the whole watch, so two rounds never decide at the same time. */
export class Veille extends DurableObject {
  async noter(resultat, maintenant) {
    const avant = await this.ctx.storage.get("etat");
    let { etat, message } = decider(avant, resultat, maintenant);
    if (message) {
      try {
        const destinataire = String(this.env.DESTINATAIRE || "").trim().toLowerCase();
        if (!ADRESSE.test(destinataire)) throw Object.assign(new Error("DESTINATAIRE absent"), { code: "E_DESTINATAIRE" });
        await this.env.ALERTE.send({ to: destinataire, from: EXPEDITEUR, subject: message.sujet, text: message.texte });
      } catch (erreur) {
        // Only the kind of error is written to the logs, never the address or the message.
        console.log(JSON.stringify({ envoi: "refuse", code: erreur?.code || erreur?.name || "inconnu" }));
        etat = nonEnvoye(avant, etat, message.genre);
        message = null;
      }
    }
    await this.ctx.storage.put("etat", etat);
    return { ok: resultat.ok, envoye: Boolean(message) };
  }
}
