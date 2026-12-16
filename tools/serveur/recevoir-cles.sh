#!/usr/bin/env bash
# Recoit des cles envoyees par tools\envoyer-cles-serveur.ps1, une par ligne NOM=VALEUR sur l'entree standard (jamais en
# argument, jamais affichees), et les ecrit dans le fichier des secrets du service. En root :
#   ... | sudo bash recevoir-cles.sh [fichier]      (fichier : /etc/waka/waka.env par defaut)
set -euo pipefail
umask 077
ENV="${1:-/etc/waka/waka.env}"
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -f "$ENV" ]] || { echo "Fichier des secrets absent : lancer d'abord installer-serveur.sh." >&2; exit 1; }
ALLOWED='^(WAKA_COOMS_KEY|WAKA_COOMS_URL|WAKA_GOOGLE_SERVER_KEY|WAKA_SASPAY_KEY|WAKA_SASPAY_WEBHOOK_SECRET|WAKA_SASPAY_EMAIL|WAKA_GOOGLE_OAUTH_CLIENT_IDS|WAKA_CLOUDFLARE_EMAIL_TOKEN|WAKA_CLOUDFLARE_ACCOUNT_ID|WAKA_FOUNDER_EMAIL|WAKA_FCM_SERVICE_ACCOUNT|WAKA_SUPPORT_MAIL_SECRET|WAKA_MAPBOX_PUBLIC_TOKEN)$'
count=0
while IFS= read -r line || [[ -n "$line" ]]; do
  line="${line%$'\r'}"
  line="${line#$'\xef\xbb\xbf'}"   # marque UTF-8 (BOM) que Windows PowerShell peut placer devant la premiere ligne
  [[ -z "$line" ]] && continue
  name="${line%%=*}"
  value="${line#*=}"
  [[ "$name" =~ $ALLOWED ]] || { echo "  Nom refuse : $name" >&2; continue; }
  if [[ "$name" == WAKA_FCM_SERVICE_ACCOUNT ]]; then
    # Le compte de service Firebase (K45) : son fichier JSON en Base64, sur une ligne.
    # Longueur verifiee a part : bash refuse un nombre de repetitions superieur a 255 dans une expression ({100,16000}).
    [[ "$value" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] && (( ${#value} >= 100 && ${#value} <= 16000 )) ||
      { echo "  Valeur refusee pour $name (format)" >&2; continue; }
  else
    [[ "$value" =~ ^[!-~]{1,300}$ ]] || { echo "  Valeur refusee pour $name (format)" >&2; continue; }
  fi
  tmp="$(mktemp "$(dirname "$ENV")/.env.XXXXXX")"
  grep -v "^$name=" "$ENV" > "$tmp" || true
  printf '%s=%s\n' "$name" "$value" >> "$tmp"
  chown --reference="$ENV" "$tmp"; chmod --reference="$ENV" "$tmp"
  mv "$tmp" "$ENV"
  echo "  $name : recu (${#value} caracteres)"
  count=$((count + 1))
done
unset line value
echo "$count cle(s) enregistree(s)."
if [[ "$ENV" == /etc/waka/waka.env && -f /opt/waka/waka-backend.jar ]]; then
  # Only what the service writes after this restart: it may have been retrying on its own before.
  since="$(date '+%Y-%m-%d %H:%M:%S')"
  sleep 1
  systemctl restart waka
  for i in $(seq 1 45); do
    out="$(journalctl -u waka --since "$since" --no-pager -o cat 2>/dev/null)"
    if grep -q APPLICATION_READY <<<"$out"; then echo "Ouimoon est demarre."; exit 0; fi
    code="$(grep -oE "PRODUCTION_[A-Z]+_REQUIRED" <<<"$out" | tail -1 || true)"
    if [[ -n "$code" ]]; then echo "Ouimoon attend encore une cle : $code"; exit 0; fi
    sleep 2
  done
  echo "Ouimoon n'a pas repondu dans le delai : sudo journalctl -u waka -n 20 --no-pager"
fi
