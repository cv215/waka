#!/usr/bin/env bash
# Installe WAKA sur un serveur Ubuntu neuf (OVH VPS, Ubuntu 24.04 LTS ou plus recent), UNE SEULE FOIS, en root :
#   sudo bash installer-serveur.sh ouimoon.com
# Ce que fait le script :
#   - mises a jour de securite automatiques, pare-feu (seulement SSH, HTTP, HTTPS) ;
#   - Java 21, MySQL (ecoute 127.0.0.1 seulement, connexions chiffrees obligatoires), Caddy (HTTPS automatique) ;
#   - base waka_prod et compte limite waka_prod, mot de passe aleatoire jamais affiche ;
#   - cle maitresse de chiffrement des donnees, creee une fois dans /etc/waka/waka.env (A SAUVEGARDER) ;
#   - service waka (demarre au boot, relance s'il tombe), sauvegarde quotidienne de la base.
# Ensuite : configurer-services.sh (cles Cooms, SasPay, Google), puis tools\deployer.ps1 depuis le PC.
set -euo pipefail
umask 077

DOMAIN="${1:-}"
if [[ ! "$DOMAIN" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$ ]]; then
  echo "Usage : sudo bash installer-serveur.sh <domaine>   (exemple : ouimoon.com)" >&2; exit 1
fi
[[ $EUID -eq 0 ]] || { echo "A lancer avec sudo." >&2; exit 1; }
[[ -f /etc/waka/waka.env ]] && { echo "WAKA est deja installe sur ce serveur (/etc/waka/waka.env existe) : rien n'est modifie." >&2; exit 1; }

echo "== Paquets et mises a jour de securite"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get -y -q upgrade
apt-get -y -q install openjdk-21-jre-headless mysql-server caddy ufw unattended-upgrades openssl
dpkg-reconfigure -f noninteractive unattended-upgrades

echo "== Pare-feu : SSH, HTTP et HTTPS seulement"
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null

echo "== MySQL : 127.0.0.1 seulement, chiffrement obligatoire"
cat > /etc/mysql/mysql.conf.d/zz-waka.cnf <<'EOF'
[mysqld]
bind-address=127.0.0.1
mysqlx=OFF
require_secure_transport=ON
tls_version=TLSv1.2,TLSv1.3
local_infile=OFF
character-set-server=utf8mb4
collation-server=utf8mb4_0900_ai_ci
binlog_expire_logs_seconds=259200
max_connections=40
EOF
# umask 077 above: MySQL runs as its own user and must be able to read this file.
chmod 0644 /etc/mysql/mysql.conf.d/zz-waka.cnf
systemctl restart mysql
mysql --protocol=socket -N -e 'SELECT @@require_secure_transport' | grep -qx 1 || { echo "Reglages MySQL non appliques." >&2; exit 1; }
DB_PASSWORD="$(openssl rand -base64 33 | tr -dc 'A-Za-z0-9' | head -c 32)"
mysql --protocol=socket <<EOF
CREATE DATABASE waka_prod CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
CREATE USER 'waka_prod'@'localhost' IDENTIFIED BY '${DB_PASSWORD}' REQUIRE SSL;
EOF

echo "== Compte systeme et dossiers"
id waka >/dev/null 2>&1 || useradd --system --home /var/lib/waka --shell /usr/sbin/nologin waka
install -d -o root -g waka -m 0750 /etc/waka
install -d -o waka -g waka -m 0700 /var/lib/waka /var/lib/waka/app
install -d -o root -g root -m 0755 /opt/waka /srv/waka /srv/waka/web /srv/waka/admin
install -d -o root -g root -m 0700 /var/backups/waka

echo "== Certificat public de MySQL pour le serveur WAKA"
CA=/var/lib/mysql/ca.pem
[[ -f "$CA" ]] || { echo "Certificat MySQL absent ($CA)." >&2; exit 1; }
rm -f /etc/waka/mysql-ca.p12
keytool -importcert -noprompt -alias waka-mysql-ca -storetype PKCS12 -storepass changeit -file "$CA" -keystore /etc/waka/mysql-ca.p12 >/dev/null 2>&1
chown root:waka /etc/waka/mysql-ca.p12; chmod 0640 /etc/waka/mysql-ca.p12

echo "== Fichier des secrets du service (/etc/waka/waka.env)"
MASTER_KEY="$(openssl rand -base64 32)"
STORE_URL="file:/etc/waka/mysql-ca.p12"
cat > /etc/waka/waka.env <<EOF
# Secrets du service WAKA. Lisible seulement par root et le service. Jamais dans Git, jamais par message.
# La cle maitresse chiffre les donnees personnelles : SANS ELLE, LA BASE EST ILLISIBLE. La sauvegarder hors du serveur.
WAKA_LOCAL_MASTER_KEY=${MASTER_KEY}
WAKA_LOCAL_DIR=/var/lib/waka/app
WAKA_DB_URL=jdbc:mysql://127.0.0.1:3306/waka_prod?sslMode=VERIFY_CA&allowPublicKeyRetrieval=false&connectTimeout=5000&socketTimeout=5000&trustCertificateKeyStoreUrl=${STORE_URL}&trustCertificateKeyStorePassword=changeit&trustCertificateKeyStoreType=PKCS12
WAKA_DB_USER=waka_prod
WAKA_DB_PASSWORD=${DB_PASSWORD}
# Sites autorises a appeler le serveur : l'administration et le site lui-meme. Derriere Caddy, le serveur voit
# http://127.0.0.1 : sans le site ici, il prend chaque demande du site pour celle d'un autre site et la refuse (403).
# Le cote chauffeur (chauffeur.<domaine>, 9 decembre 2026) appelle le serveur du domaine : il est autorise comme le site.
WAKA_ADMIN_WEB_ORIGINS=https://admin.${DOMAIN},https://${DOMAIN},https://chauffeur.${DOMAIN}
# Renseignes par configurer-services.sh :
WAKA_COOMS_KEY=
WAKA_COOMS_URL=
WAKA_SASPAY_KEY=
WAKA_SASPAY_WEBHOOK_SECRET=
WAKA_SASPAY_EMAIL=
WAKA_GOOGLE_SERVER_KEY=
# Premier agent (une seule fois) : identifiant de compte lu dans l'application, puis redemarrer le service.
WAKA_LOCAL_FOUNDER_ACCOUNT=
EOF
chown root:waka /etc/waka/waka.env; chmod 0640 /etc/waka/waka.env
unset DB_PASSWORD MASTER_KEY

echo "== Service waka"
HERE="$(cd "$(dirname "$0")" && pwd)"
install -o root -g root -m 0644 "$HERE/waka.service" /etc/systemd/system/waka.service
systemctl daemon-reload
# Les droits du service sur la base sont donnes avant chaque demarrage, table par table (historique de l'argent en ajout seul).
bash "$HERE/proteger-base.sh"
systemctl enable waka >/dev/null

echo "== HTTPS (Caddy) pour ${DOMAIN} et admin.${DOMAIN}"
sed "s/__DOMAIN__/${DOMAIN}/g" "$HERE/Caddyfile.modele" > /etc/caddy/Caddyfile
chmod 0644 /etc/caddy/Caddyfile
systemctl reload caddy || systemctl restart caddy

echo "== Sauvegarde quotidienne de la base (14 jours gardes)"
cat > /etc/cron.daily/waka-sauvegarde <<'EOF'
#!/bin/sh
set -e
umask 077
mysqldump --protocol=socket --single-transaction --routines --triggers waka_prod | gzip > /var/backups/waka/waka_prod-$(date +%Y%m%d).sql.gz
find /var/backups/waka -name 'waka_prod-*.sql.gz' -mtime +14 -delete
EOF
chmod 0700 /etc/cron.daily/waka-sauvegarde

echo
echo "Installation terminee."
echo "1. Sauvegarde MAINTENANT la cle maitresse : sudo cat /etc/waka/waka.env  (ligne WAKA_LOCAL_MASTER_KEY), dans ton coffre."
echo "2. Renseigne les services : sudo bash configurer-services.sh"
echo "3. Depuis ton PC : tools\\deployer.ps1 (serveur, application web, administration)."
