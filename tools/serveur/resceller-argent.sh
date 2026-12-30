#!/usr/bin/env bash
# Le serveur scelle chaque ligne d'argent et chaque droit de l'administration ; ce qu'il n'a pas ecrit lui-meme est tenu
# pour une fraude (retraits arretes, fondateur prevenu). Ce script lui fait sceller la base TELLE QU'ELLE EST, une fois.
# En root, seulement dans ces cas :
#   - un programme d'avant les sceaux (avant V84) a ete remis en service un moment, puis le nouveau est revenu ;
#   - une ancienne sauvegarde de la base a ete remise en place.
# Il montre d'abord tout ce qui serait tenu pour vrai, puis ne fait sceller que cela : si quelque chose a change entre-temps,
# rien n'est scelle. Jamais apres une alerte dont la cause n'est pas connue : de l'argent invente deviendrait vrai.
#   sudo bash /opt/waka/resceller-argent.sh
# L'authentificateur du fondateur est perdu (rien n'est scelle, rien d'autre ne change) :
#   sudo bash /opt/waka/resceller-argent.sh --authentificateur
# Le service redemarre une fois (authentificateur) ou deux fois (sceaux) : quelques secondes d'arret a chaque fois.
set -euo pipefail
umask 077
ENV=/etc/waka/waka.env
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ $# -eq 0 || ( $# -eq 1 && "$1" == "--authentificateur" ) ]] || { echo "Usage : sudo bash resceller-argent.sh [--authentificateur]" >&2; exit 1; }
[[ -f "$ENV" ]] || { echo "Fichier des reglages absent : $ENV" >&2; exit 1; }
sql() { mysql --protocol=socket --batch --skip-column-names waka_prod -e "$1"; }
# Ecrit un reglage pour un seul demarrage ; sans argument, l'enleve.
regler() {
  local tmp
  tmp="$(mktemp "$(dirname "$ENV")/.env.XXXXXX")"
  grep -vE '^(WAKA_RESEAL|WAKA_NEW_AUTHENTICATOR)=' "$ENV" > "$tmp" || true
  # Un fichier sans retour a la ligne a la fin collerait le reglage a une cle.
  [[ ! -s "$tmp" || -z "$(tail -c 1 "$tmp")" ]] || echo >> "$tmp"
  [[ $# -eq 0 ]] || printf '%s\n' "$1" >> "$tmp"
  chown --reference="$ENV" "$tmp"; chmod --reference="$ENV" "$tmp"
  mv "$tmp" "$ENV"
}
lignes() { journalctl -u waka --since "$since" --no-pager -o cat; }
redemarrer() {
  since="$(date '+%Y-%m-%d %H:%M:%S')"
  sleep 1
  systemctl restart waka
  for _ in $(seq 1 90); do
    if [[ -n "$(lignes | grep APPLICATION_READY)" ]]; then return 0; fi
    sleep 2
  done
  echo "Le service n'a pas repondu dans le delai : sudo journalctl -u waka -n 20 --no-pager" >&2
  return 1
}
trap 'regler' EXIT

if [[ "${1:-}" == "--authentificateur" ]]; then
  echo "Le code a six chiffres du fondateur ne marchera plus. Un nouvel authentificateur pourra etre ajoute depuis son compte,"
  echo "avec son adresse et son mot de passe, sur la page de connexion de l'administration."
  read -r -p "Ecrire NOUVEAU pour continuer : " reponse
  [[ "$reponse" == NOUVEAU ]] || { echo "Rien n'a ete fait."; exit 1; }
  regler "WAKA_NEW_AUTHENTICATOR=$(date -u +%Y-%m-%dT%H:%M)"
  redemarrer
  if [[ -n "$(lignes | grep FOUNDER_AUTHENTICATOR_FORGOTTEN)" ]]; then echo "Fait : ajouter le nouvel authentificateur maintenant."; exit 0; fi
  echo "Rien n'a change : le compte du fondateur n'a pas ete reconnu (adresse WAKA_FOUNDER_EMAIL, droits) ou la demande a deja servi." >&2
  exit 1
fi

echo "Alertes inscrites : $(sql 'SELECT COUNT(*) FROM ledger_alarm') (derniere : $(sql "SELECT COALESCE(MAX(raised_at),'aucune') FROM ledger_alarm"))."
echo "Le service redemarre et relit tout, sans rien changer..."
regler "WAKA_RESEAL=look"
redemarrer
vu="$(lignes | sed -n 's/.*SCEAUX //p')"
empreinte="$(sed -n 's/^EMPREINTE \([0-9a-f]\{32\}\)$/\1/p' <<<"$vu")"
if [[ "$(tail -n 1 <<<"$vu")" != FIN || -n "$(grep '^ECHEC' <<<"$vu")" || ${#empreinte} -ne 32 ]]; then
  echo "La lecture n'est pas allee jusqu'au bout : rien n'a ete scelle. sudo journalctl -u waka -n 40 --no-pager" >&2
  exit 1
fi
echo
echo "Ce qui n'a pas de sceau (les 20 premiers de chaque sorte, puis le nombre) :"
grep -vE '^(FIN|EMPREINTE .*|DEPART .*)$' <<<"$vu" | sed 's/^/  /'
echo
echo "A verifier un par un : chaque montant_xaf, et chaque ligne GRANT (droit), POST (poste), INVITATION, OFFER (offre), PAYMENT,"
echo "REFUND, BONUS (parrainage), FACTOR (authentificateur). Tout cela sera tenu pour vrai, et les retraits rouvriront."
echo "\"laisses\" : mots de passe, numeros et adresses changes sans le serveur. Ils ne sont pas scelles : ces personnes refont"
echo "leur mot de passe ou leur numero avec un code recu par e-mail. PAYMENT_REFERENCE et WITHDRAWAL_REFERENCE : depots et"
echo "retraits encore en attente ; le super administrateur les regle dans Argent, apres les avoir regardes chez SasPay."
echo "Apres la remise d'une ancienne sauvegarde : regler d'abord les ecarts avec SasPay (docs/mise-en-ligne/base_protegee.md)."
echo "Au moindre doute, ne pas continuer."
read -r -p "Ecrire SCELLER pour continuer : " reponse
[[ "$reponse" == SCELLER ]] || { echo "Rien n'a ete scelle."; exit 1; }
regler "WAKA_RESEAL=$(date -u +%Y-%m-%dT%H:%M)/$empreinte"
redemarrer
if [[ -n "$(lignes | grep 'SCEAUX CHANGE')" ]]; then
  echo "Quelque chose a change depuis la lecture : rien n'a ete scelle. Relancer ce script et relire." >&2
  exit 1
fi
echo "Base scellee a nouveau. Derniers points de controle :"
sql "SELECT seq,kind,line_count,created_at FROM ledger_checkpoint ORDER BY seq DESC LIMIT 2"
