#!/usr/bin/env bash
# Protege l'historique de l'argent dans la base du serveur (fondateur, 16 decembre 2026). En root, une seule fois :
#   sudo bash proteger-base.sh              installe preparer-base.sh et resceller-argent.sh ; le premier est lance avant chaque demarrage du service waka
#   sudo bash proteger-base.sh --annuler    rend au service les droits d'avant (en cas de besoin seulement)
# La protection prend effet au prochain demarrage du service : ce script ne le redemarre pas lui-meme.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
REGLAGE=/etc/systemd/system/waka.service.d/10-base-protegee.conf
if [[ "${1:-}" == "--annuler" ]]; then
  rm -f "$REGLAGE" /opt/waka/.base-protegee
  systemctl daemon-reload
  mysql --protocol=socket -e "GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, INDEX, REFERENCES ON waka_prod.* TO 'waka_prod'@'localhost'; DROP USER IF EXISTS 'waka_migration'@'localhost';"
  echo "Protection retiree : le service a de nouveau tous les droits sur sa base."
  exit 0
fi
[[ $# -eq 0 ]] || { echo "Usage : sudo bash proteger-base.sh [--annuler]" >&2; exit 1; }
install -o root -g root -m 0755 "$HERE/preparer-base.sh" /opt/waka/preparer-base.sh
# Garde sur le serveur pour le jour ou il faudra reprendre apres une panne (docs/mise-en-ligne/base_protegee.md).
install -o root -g root -m 0750 "$HERE/resceller-argent.sh" /opt/waka/resceller-argent.sh
install -d -o root -g root -m 0755 "$(dirname "$REGLAGE")"
cat > "$REGLAGE" <<'CONF'
[Service]
# En root et avant chaque demarrage : migrations par un compte de passage, puis droits du service limites.
ExecStartPre=+/opt/waka/preparer-base.sh
TimeoutStartSec=15min
CONF
chmod 0644 "$REGLAGE"
systemctl daemon-reload
echo "Protection installee. Elle prend effet au prochain demarrage du service waka."
