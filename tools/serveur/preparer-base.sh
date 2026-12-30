#!/usr/bin/env bash
# Lance par systemd, en root, avant CHAQUE demarrage du service waka (voir proteger-base.sh). Fondateur, 16 decembre 2026 :
# meme quelqu'un qui aurait vole le mot de passe de la base ne doit pas pouvoir modifier l'historique de l'argent.
#   1. programme nouveau : la base est copiee dans /var/backups/waka, puis ses migrations sont appliquees par un compte
#      cree pour cette minute et supprime aussitot ;
#   2. le compte du service ne garde que le droit de lire et d'ecrire des lignes, table par table. Pour l'historique de
#      l'argent, ses sceaux et le journal des actions : lire et ajouter seulement, jamais modifier ni effacer, ni choisir
#      le numero d'une ligne (la derniere place possible, prise par un intrus, arreterait toutes les ecritures).
# Si quelque chose manque, le service ne demarre pas (systemd reessaie). Aucun mot de passe n'est affiche ni garde.
set -euo pipefail
umask 077
JAR=/opt/waka/waka-backend.jar
ETAT=/opt/waka/.base-protegee
SAUVEGARDES=/var/backups/waka
BASE=waka_prod
COMPTE="'waka_prod'@'localhost'"
PASSAGER="'waka_migration'@'localhost'"
# Lire et ajouter seulement. flyway_schema_history (la liste des migrations) : lire seulement.
AJOUT_SEUL=" ledger_entry ledger_late_seal ledger_checkpoint ledger_alarm money_seal provider_check audit_event "
# Un ecart avec SasPay : le service le ferme, il ne peut ni l'effacer ni en changer les montants.
ECARTS=" provider_gap "
FERMETURE="closed_at, closed_by, close_reason"
LECTURE_SEULE=" flyway_schema_history "

[[ $EUID -eq 0 ]] || { echo "A lancer en root." >&2; exit 1; }
sql() { mysql --protocol=socket --batch --skip-column-names "$@"; }
dire() { echo "BASE $*"; }

[[ -f "$JAR" ]] || { echo "BASE programme absent : $JAR" >&2; exit 1; }
empreinte="$(sha256sum "$JAR" "$0" | sha256sum | cut -d' ' -f1)"
# La derniere migration inscrite dans la base : une ancienne sauvegarde remise en place fait tout refaire.
rang() { sql -e "SELECT COALESCE(MAX(installed_rank),0) FROM $BASE.flyway_schema_history" 2>/dev/null; }
garde="$(cat "$ETAT" 2>/dev/null || true)"
if [[ "${garde%% *}" == "$empreinte" ]]; then
  # Rien de nouveau. Une base encore arretee n'empeche pas le service de demarrer : il la retrouve tout seul.
  if ! existe="$(sql -e "SELECT COUNT(*) FROM mysql.user WHERE User='waka_migration'" 2>/dev/null)"; then dire "injoignable pour le moment"; exit 0; fi
  if [[ "$garde" == "$empreinte $(rang || echo 0)" ]]; then
    [[ "$existe" == 0 ]] || sql -e "DROP USER IF EXISTS $PASSAGER"
    exit 0
  fi
  dire "la base a change depuis le dernier demarrage : droits et migrations a refaire"
fi

supprimer_passager() { sql -e "DROP USER IF EXISTS $PASSAGER"; }
supprimer_passager
trap supprimer_passager EXIT
# Un programme d'avant ce jour n'a pas ce mode : il ne peut que reprendre une base deja a jour (retour en arriere).
nouveau=non
if grep -q 'infrastructure/MigrationsOnly.class' "$JAR"; then nouveau=oui; fi
if [[ "$nouveau" == oui ]]; then
  # MySQL ne sait pas annuler une migration arretee au milieu : la base telle qu'elle est, service arrete, est gardee.
  # Le nom sans date est celui d'un essai non termine : il n'est jamais remplace par une base a moitie changee. Sans cette
  # copie (disque plein...), rien n'est change : une migration arretee au milieu ne pourrait pas etre reprise.
  copie="$SAUVEGARDES/waka_prod-avant-${empreinte:0:12}.sql.gz"
  install -d -o root -g root -m 0700 "$SAUVEGARDES"
  if [[ ! -s "$copie" ]]; then
    if mysqldump --protocol=socket --single-transaction --routines --triggers "$BASE" | gzip > "$copie.cours" && [[ -s "$copie.cours" ]]; then
      mv "$copie.cours" "$copie"
      dire "copie d'avant migration : $copie"
    else
      rm -f "$copie.cours"
      echo "BASE copie d'avant migration impossible (place sur le disque ?) : rien n'est change, le service ne demarre pas" >&2
      exit 1
    fi
  fi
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
  # Il ne recoit que l'adresse de la base et ce mot de passe : aucune cle du service. Pas « env -i », dont la ligne de
  # commande se lit depuis les autres programmes.
  if ! ( adresse="$WAKA_DB_URL"; passe="$secret"
      while IFS= read -r nom; do [[ "$nom" == PATH ]] || unset "$nom"; done < <(compgen -e)
      export LANG=C.UTF-8 WAKA_MIGRATIONS_ONLY=on WAKA_DB_URL="$adresse" WAKA_DB_USER=waka_migration WAKA_DB_PASSWORD="$passe"
      exec runuser -u waka-migration -g waka -- /usr/bin/java -Xmx256m -jar "$JAR" ); then
    echo "BASE migrations arretees : le service ne demarre pas. Reprise : docs/mise-en-ligne/base_protegee.md" >&2
    exit 1
  fi
  unset secret
  supprimer_passager
fi

# Les droits du service, refaits en entier depuis la liste des tables d'aujourd'hui.
tables="$(sql -e "SELECT TABLE_NAME FROM information_schema.TABLES WHERE TABLE_SCHEMA='$BASE' AND TABLE_TYPE='BASE TABLE' ORDER BY TABLE_NAME")"
manquantes=""
for table in $AJOUT_SEUL $ECARTS $LECTURE_SEULE; do grep -qx "$table" <<<"$tables" || manquantes+=" $table"; done
if [[ -n "$manquantes" ]]; then
  [[ "$nouveau" == non ]] || { echo "BASE tables attendues absentes :$manquantes" >&2; exit 1; }
  # Ancien programme sur une ancienne base : le site ne reste pas coupe pour autant.
  dire "ATTENTION ancien programme : tables pas encore creees, non protegees :$manquantes"
fi
# Les colonnes que le service remplit lui-meme : toutes, sauf le numero donne par MySQL (table.colonne).
numeros="$(sql -e "SELECT CONCAT(TABLE_NAME,'.',COLUMN_NAME) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$BASE' AND EXTRA LIKE '%auto_increment%'" | tr '\n' ' ')"
numerotees=" $(sed 's/\.[^ ]*//g' <<<"$numeros") "
ajouter() {
  if [[ "$numerotees" != *" $1 "* ]]; then echo INSERT; return; fi
  local colonnes
  colonnes="$(sql -e "SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$BASE' AND TABLE_NAME='$1' AND EXTRA NOT LIKE '%auto_increment%' ORDER BY ORDINAL_POSITION" | paste -sd, -)"
  [[ "$colonnes" =~ ^[a-z0-9_,]+$ ]] || return 1
  echo "INSERT ($colonnes)"
}
{
  echo "REVOKE ALL PRIVILEGES, GRANT OPTION FROM $COMPTE;"
  while IFS= read -r table; do
    [[ "$table" =~ ^[a-z0-9_]+$ ]] || { echo "BASE nom de table inattendu" >&2; exit 1; }
    case "$table" in
      flyway_schema_history) droits="SELECT" ;;
      *) droits="SELECT, INSERT, UPDATE, DELETE"
         if [[ "$AJOUT_SEUL" == *" $table "* ]]; then ajout="$(ajouter "$table")"; droits="SELECT, $ajout"; fi
         if [[ "$ECARTS" == *" $table "* ]]; then ajout="$(ajouter "$table")"; droits="SELECT, $ajout, UPDATE ($FERMETURE)"; fi ;;
    esac
    echo "GRANT $droits ON $BASE.$table TO $COMPTE;"
  done <<<"$tables"
} > "$ETAT.sql"
sql < "$ETAT.sql"
rm -f "$ETAT.sql"

# Relu dans la base : rien de plus large, l'historique en ajout seulement, sans choix du numero.
liste() { tr -s ' ' '\n' <<<"$1" | sed -n "s/..*/'&'/p" | paste -sd, -; }
trop="$(sql -e "SELECT (SELECT COUNT(*) FROM mysql.db WHERE User='waka_prod') + (SELECT COUNT(*) FROM information_schema.USER_PRIVILEGES WHERE GRANTEE=\"$COMPTE\" AND PRIVILEGE_TYPE<>'USAGE')
  + (SELECT COUNT(*) FROM information_schema.TABLE_PRIVILEGES WHERE GRANTEE=\"$COMPTE\" AND (PRIVILEGE_TYPE NOT IN ('SELECT','INSERT','UPDATE','DELETE') OR IS_GRANTABLE='YES'
      OR TABLE_NAME IN ($(liste "$AJOUT_SEUL$ECARTS")) AND PRIVILEGE_TYPE<>'SELECT'
        AND NOT (PRIVILEGE_TYPE='INSERT' AND TABLE_NAME NOT IN ($(liste "$numerotees")))
      OR TABLE_NAME='flyway_schema_history' AND PRIVILEGE_TYPE<>'SELECT'))
  + (SELECT COUNT(*) FROM information_schema.COLUMN_PRIVILEGES WHERE GRANTEE=\"$COMPTE\" AND NOT (PRIVILEGE_TYPE='INSERT' AND TABLE_NAME IN ($(liste "$AJOUT_SEUL$ECARTS"))
        AND CONCAT(TABLE_NAME,'.',COLUMN_NAME) NOT IN ($(liste "$numeros"))
      OR PRIVILEGE_TYPE='UPDATE' AND TABLE_NAME IN ($(liste "$ECARTS")) AND COLUMN_NAME IN ($(liste "${FERMETURE//,/}"))))")"
[[ "$trop" == 0 ]] || { echo "BASE droits trop larges : $trop" >&2; exit 1; }
echo "$empreinte $(rang)" > "$ETAT"
# Tous les essais sont termines, meme celui d'un autre programme : chaque copie prend la date et la version de la base. Sans
# cela, une copie ancienne serait reprise plus tard pour celle d'avant la migration. (Gardee 14 jours, comme les autres.)
for copie in "$SAUVEGARDES"/waka_prod-avant-????????????.sql.gz; do
  [[ -f "$copie" ]] || continue
  mv "$copie" "${copie%.sql.gz}-$(date +%Y%m%d-%H%M%S)-v$(rang).sql.gz"
done
dire "protegee : $(wc -l <<<"$tables") tables, historique de l'argent en ajout seulement"
