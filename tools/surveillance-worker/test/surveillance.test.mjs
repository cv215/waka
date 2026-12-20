import { test } from "node:test";
import assert from "node:assert/strict";
import { decider, nonEnvoye, duree, CONFIRMATIONS, RAPPEL_MS } from "../src/decider.js";
import { verifier } from "../src/verifier.js";

const OK = { ok: true, problemes: [] };
const KO = { ok: false, problemes: [{ nom: "la base de données", detail: "réponse 503" }] };
const T0 = Date.parse("2026-12-19T21:04:00Z"); // un samedi soir
const MIN = 60_000;

function suite(etat, rondes) {
  const messages = [];
  for (const [resultat, quand] of rondes) {
    const r = decider(etat, resultat, quand);
    etat = r.etat;
    if (r.message) messages.push(r.message);
  }
  return { etat, messages };
}

test("la première ronde dit que la surveillance est en place, une seule fois", () => {
  const { messages } = suite(undefined, [[OK, T0], [OK, T0 + 5 * MIN], [OK, T0 + 10 * MIN]]);
  assert.deepEqual(messages.map((m) => m.genre), ["en-place"]);
  assert.match(messages[0].texte, /22 h 04 le samedi 19 décembre, heure de Paris \(22 h 04 à Douala\)/);
});

test("une seule ronde manquée ne prévient personne ; deux de suite préviennent", () => {
  const depart = suite(undefined, [[OK, T0]]).etat;
  const hoquet = suite(depart, [[KO, T0 + 5 * MIN], [OK, T0 + 10 * MIN]]);
  assert.deepEqual(hoquet.messages, []);
  const panne = suite(depart, [[KO, T0 + 5 * MIN], [KO, T0 + 10 * MIN]]);
  assert.equal(CONFIRMATIONS, 2);
  assert.deepEqual(panne.messages.map((m) => m.genre), ["alerte"]);
  assert.equal(panne.messages[0].sujet, "Ouimoon ne répond plus");
  assert.match(panne.messages[0].texte, /depuis 22 h 09/, "the time of the first failed round");
  assert.match(panne.messages[0].texte, /- la base de données : réponse 503/);
});

test("un rappel toutes les 3 heures, puis le retour avec la durée de la panne", () => {
  let { etat } = suite(undefined, [[OK, T0], [KO, T0 + 5 * MIN], [KO, T0 + 10 * MIN]]);
  const rondes = [];
  for (let t = T0 + 15 * MIN; t <= T0 + 10 * MIN + RAPPEL_MS * 2 + 5 * MIN; t += 5 * MIN) rondes.push([KO, t]);
  const fin = T0 + 10 * MIN + RAPPEL_MS * 2 + 10 * MIN;
  rondes.push([OK, fin]);
  const { messages, etat: apres } = suite(etat, rondes);
  assert.deepEqual(messages.map((m) => m.genre), ["rappel", "rappel", "retour"], "13 h of outage would be 4 reminders, not 156 e-mails");
  assert.match(messages[0].sujet, /toujours en panne \(3 h 05\)/);
  assert.match(messages[2].texte, /La panne a duré 6 h 15\./);
  assert.equal(apres.panne, null);
});

test("un message qui n'a pas pu partir est retenté à la ronde suivante", () => {
  const depart = suite(undefined, [[OK, T0], [KO, T0 + 5 * MIN]]).etat;
  const r = decider(depart, KO, T0 + 10 * MIN);
  assert.equal(r.message.genre, "alerte");
  const repris = nonEnvoye(depart, r.etat, "alerte");
  assert.equal(decider(repris, KO, T0 + 15 * MIN).message?.genre, "alerte");
  const annonce = r.etat;
  const retour = decider(annonce, OK, T0 + 20 * MIN);
  assert.equal(retour.message.genre, "retour");
  assert.equal(decider(nonEnvoye(annonce, retour.etat, "retour"), OK, T0 + 25 * MIN).message?.genre, "retour");
  const premier = decider(undefined, OK, T0);
  assert.equal(decider(nonEnvoye(undefined, premier.etat, "en-place"), OK, T0 + 5 * MIN).message?.genre, "en-place");
});

test("chaque lundi matin, le bilan de la semaine prouve que la surveillance marche", () => {
  let { etat } = suite(undefined, [[OK, T0]]);
  const rondes = [];
  const lundi = Date.parse("2026-12-28T07:30:00Z"); // lundi 8 h 30 à Paris, plus de 7 jours après
  for (let t = T0 + 5 * MIN; t < lundi; t += 60 * MIN) rondes.push([t === T0 + 65 * MIN ? KO : OK, t]);
  rondes.push([OK, lundi], [OK, lundi + 5 * MIN]);
  const { messages } = suite(etat, rondes);
  assert.deepEqual(messages.map((m) => m.genre), ["bilan"]);
  assert.match(messages[0].sujet, /^Ouimoon cette semaine : 99,\d+ % du temps en ligne$/);
});

test("les durées se lisent simplement", () => {
  assert.equal(duree(30_000), "1 min");
  assert.equal(duree(8 * MIN), "8 min");
  assert.equal(duree(72 * MIN), "1 h 12");
  assert.equal(duree(13 * 60 * MIN), "13 h");
  assert.equal(duree(51 * 60 * MIN), "2 j 3 h");
});

test("la vérification refait un second essai avant de parler de panne", async () => {
  const vus = [];
  let tour = 0;
  const faux = async (url) => { vus.push(url); tour++; if (url.endsWith("/maps")) return new Response('{"ok":true}'); return new Response(url.endsWith("/database") ? (tour <= 3 ? "" : '{"status":"UP"}') : "<html>", { status: url.endsWith("/database") && tour <= 3 ? 503 : 200 }); };
  const attentes = [];
  const r = await verifier(faux, async (ms) => attentes.push(ms));
  assert.deepEqual(r, { ok: true, problemes: [] });
  assert.equal(attentes.length, 1);
  assert.equal(vus.length, 4, "only what failed is tried again");
});

test("une base en panne, un délai dépassé ou une redirection sont des problèmes", async () => {
  const panne = await verifier(async (url) => new Response(url.endsWith("/database") ? '{"status":"DOWN"}' : url.endsWith("/maps") ? '{"ok":true}' : "x", { status: url.endsWith("/database") ? 503 : 200 }), async () => {});
  assert.deepEqual(panne.problemes, [{ nom: "la base de données", detail: "réponse 503" }]);
  const lent = await verifier(async () => { throw Object.assign(new Error("lent"), { name: "TimeoutError" }); }, async () => {});
  assert.deepEqual(lent.problemes.map((p) => p.detail), ["aucune réponse en 10 secondes", "aucune réponse en 10 secondes", "aucune réponse en 10 secondes"]);
  const options = [];
  await verifier(async (url, o) => { options.push(o.redirect); return new Response(url.endsWith("/maps") ? '{"ok":true}' : '{"status":"UP"}'); }, async () => {});
  assert.deepEqual(options, ["follow", "follow", "follow"], "a redirection is followed, only the final answer counts");
  const inattendu = await verifier(async (url) => new Response(url.endsWith("/database") ? "<html>maintenance</html>" : url.endsWith("/maps") ? '{"ok":true}' : "x"), async () => {});
  assert.deepEqual(inattendu.problemes, [{ nom: "la base de données", detail: "réponse inattendue" }]);
});

// Fondateur, 20 décembre 2026 (« Notre moteur ») : quand un public est sur la carte Ouimoon et que notre moteur de routes
// se tait, les prix et les trajets ne se calculent plus : la surveillance le dit avec ce qu'il faut faire.
test("notre moteur de routes muet donne sa propre alerte, avec ce qu'il faut faire", async () => {
  const vus = [];
  const muet = await verifier(async (url) => {
    vus.push(url);
    if (url.endsWith("/health/maps")) return new Response('{"ok":false,"reason":"ROUTE_ENGINE_DOWN"}', { status: 503 });
    return new Response(url.endsWith("/database") ? '{"status":"UP"}' : "<html>");
  }, async () => {});
  assert.ok(vus.includes("https://ouimoon.com/api/v1/health/maps"));
  assert.deepEqual(muet.problemes, [{ nom: "notre moteur de routes (carte Ouimoon)", detail: "réponse 503", moteur: true }]);
  const depart = suite(undefined, [[OK, T0]]).etat;
  const panne = suite(depart, [[muet, T0 + 5 * MIN], [muet, T0 + 10 * MIN]]);
  assert.deepEqual(panne.messages.map((m) => m.genre), ["alerte"]);
  assert.equal(panne.messages[0].sujet, "Notre moteur de routes ne répond pas");
  assert.match(panne.messages[0].texte, /- notre moteur de routes \(carte Ouimoon\) : réponse 503/);
  assert.match(panne.messages[0].texte, /administration, section « Cartes »/);
  // With the site down too, the general alert stays.
  const tout = { ok: false, problemes: [...KO.problemes, ...muet.problemes] };
  assert.equal(suite(depart, [[tout, T0 + 5 * MIN], [tout, T0 + 10 * MIN]]).messages[0].sujet, "Ouimoon ne répond plus");
});
