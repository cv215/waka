#!/usr/bin/env bash
# Lance par systemd, en root, avant CHAQUE demarrage du service waka (voir proteger-base.sh). Fondateur, 16 decembre 2026 :
# meme quelqu'un qui aurait vole le mot de passe de la base ne doit pas pouvoir modifier l'historique de l'argent.
#   1. programme nouveau : ses migrations sont appliquees par un compte cree pour cette minute, puis supprime ;
#   2. le compte du service ne garde que le droit de lire et d'ecrire des lignes, table par table. Pour l'historique de
#      l'argent et le journal des actions : lire et ajouter seulement, jamais modifier ni effacer.
# Si quelque chose manque, le service ne demarre pas (systemd reessaie). Aucun mot de passe n'est affiche ni garde.
set -euo pipefail
umask 077
JAR=/opt/waka/waka-backend.jar
ETAT=/opt/waka/.base-protegee
BASE=waka_prod
COMPTE="'waka_prod'@'localhost'"
PASSAGER="'waka_migration'@'localhost'"
# Lire et ajouter seulement. flyway_schema_history (la liste des migrations) : lire seulement.
AJOUT_SEUL=" ledger_entry ledger_late_seal ledger_checkpoint ledger_alarm audit_event "
LECTURE_SEULE=" flyway_schema_history "

[[ $EUID -eq 0 ]] || { echo "A lancer en root." >&2; exit 1; }
sql() { mysql --protocol=socket --batch --skip-column-names "$@"; }
dire() { echo "BASE $*"; }

[[ -f "$JAR" ]] || { echo "BASE programme absent : $JAR" >&2; exit 1; }
empreinte="$(sha256sum "$JAR" "$0" | sha256sum | cut -d' ' -f1)"
if [[ "$(cat "$ETAT" 2>/dev/null || true)" == "$empreinte" ]]; then
  # Rien de nouveau. Une base encore arretee n'empeche pas le service de demarrer : il la retrouve tout seul.
  if ! existe="$(sql -e "SELECT COUNT(*) FROM mysql.user WHERE User='waka_migration'" 2>/dev/null)"; then dire "injoignable pour le moment"; exit 0; fi
  [[ "$existe" == 0 ]] || sql -e "DROP USER IF EXISTS $PASSAGER"
  exit 0
fi

supprimer_passager() { sql -e "DROP USER IF EXISTS $PASSAGER"; }
supprimer_passager
trap supprimer_passager EXIT
# Un programme d'avant ce jour n'a pas ce mode : il ne peut que reprendre une base deja a jour (retour en arriere).
if grep -q 'infrastructure/MigrationsOnly.class' "$JAR"; then
  id waka-migration >/dev/null 2>&1 || useradd --system --no-create-home --home /nonexistent --shell /usr/sbin/nologin waka-migration
  WAKA_DB_URL="${WAKA_DB_URL:-$(sed -n 's/^WAKA_DB_URL=//p' /etc/waka/waka.env)}"
  secret="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-40)"
  [[ ${#secret} -eq 40 ]] || { echo "BASE mot de passe impossible a creer" >&2; exit 1; }
  # Par l'entree standard, jamais dans la ligne de commande (visible des autres programmes).
  sql <<SQL
CREATE USER $PASSAGER IDENTIFIED BY '$secret' REQUIRE SSL;
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, INDEX, REFERENCES ON $BASE.* TO $PASSAGER;
SQL
  # Un compte systeme a part : le service lui-meme ne peut pas lire ce mot de passe dans la memoire de ce programme.
  WAKA_MIGRATIONS_ONLY=on WAKA_DB_URL="$WAKA_DB_URL" WAKA_DB_USER=waka_migration WAKA_DB_PASSWORD="$secret" \
    WAKA_LOCAL_MASTER_KEY= WAKA_SASPAY_KEY= WAKA_SASPAY_WEBHOOK_SECRET= WAKA_COOMS_KEY= WAKA_GOOGLE_SERVER_KEY= \
    runuser -u waka-migration -g waka -- /usr/bin/java -Xmx256m -jar "$JAR"
  unset secret
  supprimer_passager
fi

# Les droits du service, refaits en entier depuis la liste des tables d'aujourd'hui.
tables="$(sql -e "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA='$BASE' AND TABLE_TYPE='BASE TABLE' ORDER BY TABLE_NAME")"
for table in $AJOUT_SEUL $LECTURE_SEULE; do
  grep -qx "$table" <<<"$tables" || { echo "BASE table attendue absente : $table" >&2; exit 1; }
done
{
  echo "REVOKE ALL PRIVILEGES, GRANT OPTION FROM $COMPTE;"
  while IFS= read -r table; do
    [[ "$table" =~ ^[a-z0-9_]+$ ]] || { echo "BASE nom de table inattendu" >&2; exit 1; }
    case "$AJOUT_SEUL$LECTURE_SEULE" in *" $table "*) droits="SELECT, INSERT" ;; *) droits="SELECT, INSERT, UPDATE, DELETE" ;; esac
    case "$LECTURE_SEULE" in *" $table "*) droits="SELECT" ;; esac
    echo "GRANT $droits ON $BASE.$table TO $COMPTE;"
  done <<<"$tables"
} > "$ETAT.sql"
sql < "$ETAT.sql"
rm -f "$ETAT.sql"

# Relu dans la base : rien de plus large, et l'historique en ajout seulement.
trop="$(sql -e "SELECT (SELECT COUNT(*) FROM mysql.db WHERE User='waka_prod') + (SELECT COUNT(*) FROM information_schema.USER_PRIVILEGES WHERE GRANTEE=\"$COMPTE\" AND PRIVILEGE_TYPE<>'USAGE')
  + (SELECT COUNT(*) FROM information_schema.TABLE_PRIVILEGES WHERE GRANTEE=\"$COMPTE\" AND (PRIVILEGE_TYPE NOT IN ('SELECT','INSERT','UPDATE','DELETE') OR IS_GRANTABLE='YES'
      OR TABLE_NAME IN ('ledger_entry','ledger_late_seal','ledger_checkpoint','ledger_alarm','audit_event') AND PRIVILEGE_TYPE NOT IN ('SELECT','INSERT')
      OR TABLE_NAME='flyway_schema_history' AND PRIVILEGE_TYPE<>'SELECT'))")"
[[ "$trop" == 0 ]] || { echo "BASE droits trop larges : $trop" >&2; exit 1; }
echo "$empreinte" > "$ETAT"
dire "protegee : $(wc -l <<<"$tables") tables, historique de l'argent en ajout seulement"
