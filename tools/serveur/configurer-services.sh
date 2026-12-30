#!/usr/bin/env bash
# Renseigne les cles des services reels de WAKA sur le serveur, puis redemarre WAKA. A lancer en root :
#   sudo bash configurer-services.sh
# Chaque valeur est tapee ici (rien ne s'affiche), ecrite seulement dans /etc/waka/waka.env (root et service).
# Laisser une reponse vide garde la valeur deja enregistree.
set -euo pipefail
umask 077
ENV=/etc/waka/waka.env
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -f "$ENV" ]] || { echo "Lancer d'abord installer-serveur.sh." >&2; exit 1; }

set_value() {  # name value
  local tmp
  tmp="$(mktemp /etc/waka/.env.XXXXXX)"
  grep -v "^$1=" "$ENV" > "$tmp" || true
  printf '%s=%s\n' "$1" "$2" >> "$tmp"
  chown root:waka "$tmp"; chmod 0640 "$tmp"
  mv "$tmp" "$ENV"
}

ask() {  # name prompt regex hidden(1/0)
  local value
  while true; do
    if [[ "$4" == 1 ]]; then read -rsp "$2 : " value; echo; else read -rp "$2 : " value; fi
    value="$(printf '%s' "$value" | tr -d '[:space:]')"
    [[ -z "$value" ]] && { echo "  (inchange)"; return; }
    if [[ "$value" =~ $3 ]]; then set_value "$1" "$value"; echo "  OK (${#value} caracteres)"; return; fi
    echo "  Refuse : format inattendu, recommence."
  done
}

echo "SMS (Cooms)"
ask WAKA_COOMS_KEY "Cle API Cooms (coom_...)" '^coom_[a-z]+_[A-Za-z0-9]{16,200}$' 1
ask WAKA_COOMS_URL "Adresse de la passerelle Cooms (https://gw-XX.cooms.app)" '^https://[a-z0-9-]+\.cooms\.app$' 0
echo "Paiements (SasPay, compte REEL)"
ask WAKA_SASPAY_KEY "Cle secrete SasPay (sk_live_...)" '^sk_live_[!-~]{8,300}$' 1
ask WAKA_SASPAY_WEBHOOK_SECRET "Secret de signature du webhook SasPay" '^[!-~]{8,300}$' 1
ask WAKA_SASPAY_EMAIL "Adresse e-mail de contact des paiements" '^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}\.[A-Za-z]{2,24}$' 0
echo "Cartes (Google, cle SERVEUR)"
ask WAKA_GOOGLE_SERVER_KEY "Cle serveur Google Maps" '^[A-Za-z0-9_-]{30,60}$' 1
echo "Premier agent (facultatif, une seule fois)"
ask WAKA_LOCAL_FOUNDER_ACCOUNT "Identifiant de ton compte WAKA (accountId), ou vide" '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' 0

if [[ -f /opt/waka/waka-backend.jar ]]; then
  systemctl restart waka
  echo "WAKA redemarre. Etat : sudo journalctl -u waka -n 20 --no-pager"
  echo "Un demarrage refuse affiche PRODUCTION_..._REQUIRED : il manque alors la cle du service nomme."
else
  echo "Cles enregistrees. Le serveur WAKA n'est pas encore depose : lancer tools\\deployer.ps1 depuis le PC."
fi
