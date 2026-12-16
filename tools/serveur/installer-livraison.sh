#!/usr/bin/env bash
# Met en place une livraison deposee par tools\deployer.ps1 dans /tmp/waka-livraison, puis redemarre WAKA. En root.
# Garde la derniere version du serveur qui a demarre (/opt/waka/waka-backend.jar.precedent) pour revenir en arriere.
set -euo pipefail
SRC=/tmp/waka-livraison
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -d "$SRC" ]] || { echo "Aucune livraison dans $SRC." >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
PROGRAMME=/opt/waka/waka-backend.jar
# L'empreinte du dernier programme vu en marche par ce script.
DEMARRE=/opt/waka/.programme-demarre
PROTEGEE=/etc/systemd/system/waka.service.d/10-base-protegee.conf
empreinte() { sha256sum "$1" | cut -d' ' -f1; }
# Les sceaux de l'argent (a partir de V84) ne valent que si le compte du service ne peut rien effacer dans la base.
if [[ ! -f "$PROTEGEE" && -f "$SRC/waka-backend.jar" ]]; then
  echo "La base n'est pas encore protegee : lancer d'abord sudo bash $HERE/proteger-base.sh, puis relancer ce script." >&2
  echo "Rien n'a ete change." >&2
  exit 1
fi
# La protection de la base suit le programme (proteger-base.sh l'a installee) : sa liste de tables change avec les migrations.
if [[ -f "$HERE/preparer-base.sh" && -f "$PROTEGEE" ]]; then
  install -o root -g root -m 0755 "$HERE/preparer-base.sh" /opt/waka/preparer-base.sh
  if [[ -f "$HERE/resceller-argent.sh" ]]; then install -o root -g root -m 0750 "$HERE/resceller-argent.sh" /opt/waka/resceller-argent.sh; fi
fi
if [[ -f "$SRC/waka-backend.jar" ]]; then
  # Une livraison qui n'a pas demarre, lancee deux fois ou suivie d'une autre, ne prend jamais la place de la bonne version.
  if [[ -f "$PROGRAMME" ]]; then
    [[ -s "$DEMARRE" ]] || empreinte "$PROGRAMME" > "$DEMARRE"
    # Un demarrage plus long que l'attente de ce script (beaucoup a migrer) compte aussi, si le service marche maintenant
    # avec ce programme : parti apres que le fichier a ete pose, sinon c'est encore celui d'avant qui tourne.
    depuis="$(systemctl show waka -p ActiveEnterTimestamp --value 2>/dev/null || true)"
    parti="$([[ -n "$depuis" ]] && date -d "$depuis" +%s 2>/dev/null || echo 0)"
    if (( parti > $(stat -c %Z "$PROGRAMME") )) && systemctl is-active --quiet waka \
        && [[ "$(journalctl -u waka --since "$depuis" --no-pager -o cat)" == *APPLICATION_READY* ]]; then empreinte "$PROGRAMME" > "$DEMARRE"; fi
    if [[ "$(empreinte "$PROGRAMME")" == "$(empreinte "$SRC/waka-backend.jar")" ]]; then
      echo "Cette version est deja en place : la version d'avant reste gardee dans $PROGRAMME.precedent."
    elif [[ "$(empreinte "$PROGRAMME")" == "$(cat "$DEMARRE")" ]]; then
      cp -p "$PROGRAMME" "$PROGRAMME.precedent"
    else
      echo "La version en place n'avait pas demarre : la version d'avant reste gardee dans $PROGRAMME.precedent." >&2
    fi
  fi
  install -o root -g root -m 0644 "$SRC/waka-backend.jar" "$PROGRAMME"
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
# Founder's notebook: private text, readable by the service only (group waka), shown to the super administrator.
# Checked first (at most 256 KB, valid UTF-8), then swapped in one move so the service never reads half a file.
if [[ -f "$SRC/carnet-fondateur.md" && ! -L "$SRC/carnet-fondateur.md" ]]; then
  if [[ "$(stat -c %s "$SRC/carnet-fondateur.md")" -le 262144 ]] && iconv -f UTF-8 -t UTF-8 "$SRC/carnet-fondateur.md" >/dev/null 2>&1; then
    install -T -o root -g waka -m 0640 "$SRC/carnet-fondateur.md" /etc/waka/.carnet-fondateur.md.nouveau
    mv -f /etc/waka/.carnet-fondateur.md.nouveau /etc/waka/carnet-fondateur.md
  else
    echo "Attention : carnet du fondateur trop gros ou mal encode, l'ancien est garde." >&2
  fi
fi
rm -rf "$SRC"
# Front end (Caddy): the site's security headers follow the template shipped with the delivery, for the domain already
# served. The previous file is kept; a template Caddy rejects, or a failed reload, leaves the site as it was.
if [[ -f "$HERE/Caddyfile.modele" && -f /etc/caddy/Caddyfile ]]; then
  DOMAIN="$(sed -n 's/^admin\.\([a-z0-9.-]*\) {$/\1/p' /etc/caddy/Caddyfile | head -1)"
  if [[ "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$ ]]; then
    new="$(mktemp /etc/caddy/.Caddyfile.XXXXXX)"
    sed "s/__DOMAIN__/${DOMAIN}/g" "$HERE/Caddyfile.modele" > "$new"
    chmod 0644 "$new"
    if cmp -s "$new" /etc/caddy/Caddyfile; then
      rm -f "$new"
    elif caddy validate --config "$new" --adapter caddyfile >/dev/null 2>&1; then
      cp -p /etc/caddy/Caddyfile /etc/caddy/Caddyfile.precedent
      mv "$new" /etc/caddy/Caddyfile
      if systemctl reload caddy; then
        echo "En-tetes du site mis a jour (ancien fichier : /etc/caddy/Caddyfile.precedent)."
      else
        cp -p /etc/caddy/Caddyfile.precedent /etc/caddy/Caddyfile
        echo "Attention : Caddy n'a pas recharge le nouveau fichier, l'ancien est remis." >&2
      fi
    else
      rm -f "$new"
      echo "Attention : nouveau Caddyfile refuse par Caddy, l'ancien est garde." >&2
    fi
  else
    echo "Attention : domaine introuvable dans /etc/caddy/Caddyfile, en-tetes du site inchanges." >&2
  fi
fi
# Only what the service writes after this restart: it may have been retrying on its own before.
since="$(date '+%Y-%m-%d %H:%M:%S')"
sleep 1
if ! systemctl restart waka; then
  echo "WAKA n'a pas demarre. Les dernieres lignes :" >&2
  journalctl -u waka -n 15 --no-pager -o cat >&2
  exit 1
fi
for i in $(seq 1 60); do
  journal="$(journalctl -u waka --since "$since" --no-pager -o cat)"
  if [[ "$journal" == *APPLICATION_READY* ]]; then empreinte "$PROGRAMME" > "$DEMARRE"; echo "WAKA est en ligne."; exit 0; fi
  if grep -qE "APPLICATION_STARTUP_REJECTED|PRODUCTION_[A-Z_]+_REQUIRED" <<<"$journal"; then break; fi
  sleep 2
done
echo "WAKA n'a pas demarre. Les dernieres lignes :" >&2
journalctl -u waka -n 15 --no-pager -o cat >&2
exit 1
