#!/usr/bin/env bash
# Le serveur scelle chaque ligne d'argent et chaque droit de l'administration ; ce qu'il n'a pas ecrit lui-meme est tenu
# pour une fraude (retraits arretes, fondateur prevenu). Ce script lui fait sceller la base TELLE QU'ELLE EST, une fois.
# En root, seulement dans ces cas :
#   - un programme d'avant les sceaux (avant V84) a ete remis en service un moment, puis le nouveau est revenu ;
#   - une ancienne sauvegarde de la base a ete remise en place ;
#   - l'authentificateur d'une personne est perdu et sa ligne vient d'etre effacee de admin_totp (voir la documentation).
# Jamais apres une alerte dont la cause n'est pas connue : de l'argent invente deviendrait vrai.
#   sudo bash /opt/waka/resceller-argent.sh
set -euo pipefail
umask 077
ENV=/etc/waka/waka.env
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -f "$ENV" ]] || { echo "Fichier des reglages absent : $ENV" >&2; exit 1; }
sql() { mysql --protocol=socket --batch --skip-column-names waka_prod -e "$1"; }
echo "Lignes d'argent : $(sql 'SELECT COUNT(*) FROM ledger_entry'), dont sans sceau : $(sql 'SELECT COUNT(*) FROM ledger_entry e LEFT JOIN ledger_late_seal s ON s.entry_id=e.id WHERE e.seal IS NULL AND s.entry_id IS NULL')."
echo "Alertes inscrites : $(sql 'SELECT COUNT(*) FROM ledger_alarm') (derniere : $(sql "SELECT COALESCE(MAX(raised_at),'aucune') FROM ledger_alarm"))."
echo "Tout ce qui est dans la base en ce moment sera tenu pour vrai, et les retraits rouvriront."
read -r -p "Ecrire SCELLER pour continuer : " reponse
[[ "$reponse" == SCELLER ]] || { echo "Rien n'a ete fait."; exit 1; }
regler() {
  local tmp
  tmp="$(mktemp "$(dirname "$ENV")/.env.XXXXXX")"
  grep -v '^WAKA_RESEAL=' "$ENV" > "$tmp" || true
  [[ -z "${1:-}" ]] || printf 'WAKA_RESEAL=%s\n' "$1" >> "$tmp"
  chown --reference="$ENV" "$tmp"; chmod --reference="$ENV" "$tmp"
  mv "$tmp" "$ENV"
}
trap 'regler' EXIT
regler "$(date -u +%Y-%m-%dT%H:%M)"
since="$(date '+%Y-%m-%d %H:%M:%S')"
sleep 1
systemctl restart waka
for i in $(seq 1 90); do
  if journalctl -u waka --since "$since" --no-pager -o cat | grep -q APPLICATION_READY; then
    echo "Base scellee a nouveau. Derniers points de controle :"
    sql "SELECT seq,kind,line_count,created_at FROM ledger_checkpoint ORDER BY seq DESC LIMIT 2"
    exit 0
  fi
  sleep 2
done
echo "Le service n'a pas repondu dans le delai : sudo journalctl -u waka -n 20 --no-pager" >&2
exit 1
