#!/usr/bin/env bash
# Sauvegarde rapprochée de la base d'Ouimoon, toutes les 15 minutes (fondateur, 22 décembre 2026 : « corrige les blocages qui
# restent » ; audit du 21 décembre : une seule copie complète par jour, donc jusqu'à 24 heures d'argent et de courses perdues).
# La copie de chaque nuit (/etc/cron.daily/waka-sauvegarde) et celles d'avant chaque mise à jour restent comme avant.
#
#   sudo bash sauvegarder-base.sh --installer   installe ce script et son minuteur, puis fait une première copie
#   sudo /opt/waka/sauvegarder-base.sh          fait une copie (ce que lance le minuteur)
#
# Une copie n'est gardée que si elle est complète. Rien de son contenu n'est affiché. Un échec se lit avec
# « systemctl status ouimoon-sauvegarde », et la dernière copie n'est alors plus récente : le PC du fondateur le voit.
set -euo pipefail
umask 077
BASE="${SAUVEGARDE_BASE:-waka_prod}"
DOSSIER="${SAUVEGARDE_DOSSIER:-/var/backups/waka/quart-heure}"
GARDER_HEURES=48
# Sous cette place libre, les copies rapprochées s'arrêtent : la base elle-même en a besoin.
PLACE_KO=$((2 * 1024 * 1024))

if [[ "${1:-}" == "--installer" ]]; then
    [[ $EUID -eq 0 ]] || { echo "À lancer avec sudo." >&2; exit 1; }
    install -d -o root -g root -m 0700 "$DOSSIER"
    install -o root -g root -m 0700 "$0" /opt/waka/sauvegarder-base.sh
    cat > /etc/systemd/system/ouimoon-sauvegarde.service <<'UNITE'
[Unit]
Description=Ouimoon : copie rapprochee de la base
After=mysql.service

[Service]
Type=oneshot
ExecStart=/opt/waka/sauvegarder-base.sh
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=600
UNITE
    cat > /etc/systemd/system/ouimoon-sauvegarde.timer <<'UNITE'
[Unit]
Description=Ouimoon : copie de la base toutes les 15 minutes

[Timer]
OnCalendar=*:07/15
Persistent=true

[Install]
WantedBy=timers.target
UNITE
    systemctl daemon-reload
    systemctl enable --now ouimoon-sauvegarde.timer >/dev/null
    systemctl start ouimoon-sauvegarde.service
    echo "Installé. Dernière copie : $(ls -1 "$DOSSIER" | tail -1)"
    exit 0
fi

mkdir -p "$DOSSIER"
exec 9> "$DOSSIER/.verrou"
flock -n 9 || { echo "Une copie est déjà en cours."; exit 0; }

libre=$(df --output=avail -k "$DOSSIER" | tail -1)
(( libre > PLACE_KO )) || { echo "ECHEC : il reste moins de 2 Go sur le disque." >&2; exit 1; }

nom="$BASE-$(date -u +%Y%m%d-%H%M).sql.gz"
cours="$DOSSIER/.$nom.cours"
trap 'rm -f "$cours"' EXIT
# Une lecture d'un seul état de la base, qui ne bloque personne. pipefail : un mysqldump arrêté au milieu est un échec.
mysqldump --protocol=socket --single-transaction --quick --routines --triggers "$BASE" | gzip > "$cours"
gzip -t "$cours"
# « -- Dump completed on … », dernière ligne d'une copie complète.
[[ "$(gunzip -c "$cours" | tail -c 200)" == *"Dump completed"* ]] || { echo "ECHEC : la copie est incomplète." >&2; exit 1; }
sync -f "$cours"
mv "$cours" "$DOSSIER/$nom"

# Seulement après une copie réussie : tant que les copies échouent, les dernières bonnes restent.
find "$DOSSIER" -maxdepth 1 -type f -name "$BASE-*.sql.gz" -mmin "+$((GARDER_HEURES * 60))" -delete
echo "Copie faite : $nom, $(stat -c %s "$DOSSIER/$nom") octets."
