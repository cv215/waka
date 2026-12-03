#!/usr/bin/env bash
# Met en place une livraison deposee par tools\deployer.ps1 dans /tmp/waka-livraison, puis redemarre WAKA. En root.
# Garde la version precedente du serveur (/opt/waka/waka-backend.jar.precedent) pour revenir en arriere.
set -euo pipefail
SRC=/tmp/waka-livraison
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -d "$SRC" ]] || { echo "Aucune livraison dans $SRC." >&2; exit 1; }
if [[ -f "$SRC/waka-backend.jar" ]]; then
  [[ -f /opt/waka/waka-backend.jar ]] && cp -p /opt/waka/waka-backend.jar /opt/waka/waka-backend.jar.precedent
  install -o root -g root -m 0644 "$SRC/waka-backend.jar" /opt/waka/waka-backend.jar
fi
for part in web admin; do
  if [[ -d "$SRC/$part" ]]; then
    rm -rf "/srv/waka/$part.nouveau"
    cp -r "$SRC/$part" "/srv/waka/$part.nouveau"
    chown -R root:root "/srv/waka/$part.nouveau"; chmod -R a+rX,go-w "/srv/waka/$part.nouveau"
    rm -rf "/srv/waka/$part.ancien"
    [[ -d "/srv/waka/$part" ]] && mv "/srv/waka/$part" "/srv/waka/$part.ancien"
    mv "/srv/waka/$part.nouveau" "/srv/waka/$part"
  fi
done
rm -rf "$SRC"
# Only what the service writes after this restart: it may have been retrying on its own before.
since="$(date '+%Y-%m-%d %H:%M:%S')"
sleep 1
systemctl restart waka
for i in $(seq 1 60); do
  if journalctl -u waka --since "$since" --no-pager -o cat | grep -q APPLICATION_READY; then echo "WAKA est en ligne."; exit 0; fi
  if journalctl -u waka --since "$since" --no-pager -o cat | grep -qE "APPLICATION_STARTUP_REJECTED|PRODUCTION_[A-Z_]+_REQUIRED"; then break; fi
  sleep 2
done
echo "WAKA n'a pas demarre. Les dernieres lignes :" >&2
journalctl -u waka -n 15 --no-pager -o cat >&2
exit 1
