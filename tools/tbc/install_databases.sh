#!/usr/bin/env bash
# Fill the four CMaNGOS-TBC databases: realmd, characters and logs from the core's sql/base,
# world from the TBC-DB content repository (https://github.com/cmangos/tbc-db).
#
# The databases and their user must already exist and be empty (install.sh's "system" step
# creates them, or run the core's sql/create/db_create_mysql.sql as MySQL root). Then, as the
# user that runs the servers:
#
#   DB_USER=mangos DB_PASS='choose-a-password' ./install_databases.sh <source-dir> <tbc-db-dir>
#
# <source-dir> is the mangos-tbc checkout, <tbc-db-dir> the tbc-db checkout. The world
# database is filled by TBC-DB's own InstallFullDB.sh (its "-World" mode, then "-UpdateCore"
# for the core's sql/updates in all four databases); this script writes the
# InstallFullDB.config it reads. Database names default to the ones in the core's
# .conf.dist files; override with WORLD_DB, CHAR_DB, REALM_DB, LOGS_DB. Set AHBOT=YES when
# the core was built with the auction house bot (-DBUILD_AHBOT=ON). The script refuses to
# touch databases that already contain tables.
set -euo pipefail

SRC=$(realpath "${1:?usage: install_databases.sh <source-dir> <tbc-db-dir>}")
TBCDB=$(realpath "${2:?usage: install_databases.sh <source-dir> <tbc-db-dir>}")
DB_HOST=${DB_HOST:-localhost}
DB_PORT=${DB_PORT:-3306}
DB_USER=${DB_USER:?set DB_USER}
DB_PASS=${DB_PASS:?set DB_PASS}
WORLD_DB=${WORLD_DB:-tbcmangos}
CHAR_DB=${CHAR_DB:-tbccharacters}
REALM_DB=${REALM_DB:-tbcrealmd}
LOGS_DB=${LOGS_DB:-tbclogs}
AHBOT=${AHBOT:-NO}
LOCALES=${LOCALES:-NO}

[ -f "$SRC/sql/base/realmd.sql" ] || { echo "error: $SRC is not a mangos-tbc checkout (no sql/base/realmd.sql)" >&2; exit 1; }
[ -x "$TBCDB/InstallFullDB.sh" ] || { echo "error: $TBCDB is not a tbc-db checkout (no InstallFullDB.sh)" >&2; exit 1; }
command -v mysql >/dev/null || { echo "error: the mysql client is not installed" >&2; exit 1; }
case "$DB_PASS" in *[\"\$\`\\\ ]*) echo "error: DB_PASS must not contain spaces, quotes, \$, \` or \\ (InstallFullDB.config is a shell file)" >&2; exit 1;; esac

export MYSQL_PWD="$DB_PASS"
MYSQL=(mysql -u"$DB_USER" -h"$DB_HOST" -P"$DB_PORT" --max-allowed-packet=1G)

for db in "$WORLD_DB" "$CHAR_DB" "$REALM_DB" "$LOGS_DB"; do
    if ! "${MYSQL[@]}" -N -e "USE \`$db\`" 2>/dev/null; then
        echo "error: database '$db' doesn't exist or $DB_USER can't use it; create the databases first" >&2
        echo "       (install.sh system, or the core's sql/create/db_create_mysql.sql)" >&2
        exit 1
    fi
    tables=$("${MYSQL[@]}" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$db'")
    if [ "$tables" != "0" ]; then
        echo "error: database '$db' already has $tables tables; drop it or choose another name" >&2
        exit 1
    fi
done

echo ">>> $REALM_DB < sql/base/realmd.sql"
"${MYSQL[@]}" "$REALM_DB" < "$SRC/sql/base/realmd.sql"
echo ">>> $CHAR_DB < sql/base/characters.sql"
"${MYSQL[@]}" "$CHAR_DB" < "$SRC/sql/base/characters.sql"
echo ">>> $LOGS_DB < sql/base/logs.sql"
"${MYSQL[@]}" "$LOGS_DB" < "$SRC/sql/base/logs.sql"

# InstallFullDB.sh reads its settings from InstallFullDB.config in its own folder (a shell file
# it sources). FORCE_WAIT=NO skips its 10-second "press Ctrl+C" countdown.
cat > "$TBCDB/InstallFullDB.config" <<EOF
# Written by zrtbc tools/tbc/install_databases.sh
MYSQL_HOST="$DB_HOST"
MYSQL_PORT="$DB_PORT"
MYSQL_USERNAME="$DB_USER"
MYSQL_PASSWORD="$DB_PASS"
MYSQL_USERIP="localhost"
WORLD_DB_NAME="$WORLD_DB"
REALM_DB_NAME="$REALM_DB"
CHAR_DB_NAME="$CHAR_DB"
LOGS_DB_NAME="$LOGS_DB"
MYSQL_PATH="$(command -v mysql)"
MYSQL_DUMP_PATH="$(command -v mysqldump || true)"
CORE_PATH="$SRC"
LOCALES="$LOCALES"
FORCE_WAIT="NO"
DEV_UPDATES="NO"
AHBOT="$AHBOT"
PLAYERBOTS_DB="NO"
EOF
chmod 600 "$TBCDB/InstallFullDB.config"

# InstallFullDB.sh works with paths relative to its own folder, and calls "clear", which
# fails without a terminal; TERM=dumb keeps it quiet. It doesn't always exit non-zero on a
# failed SQL file, so its output is checked for ">>> " error lines as well.
log=$(mktemp)
trap 'rm -f "$log"' EXIT
run_installer() {
    echo ">>> InstallFullDB.sh $1"
    (cd "$TBCDB" && TERM=${TERM:-dumb} ./InstallFullDB.sh "$1" </dev/null 2>&1) | tee "$log"
    local rc=${PIPESTATUS[0]}
    if [ "$rc" != 0 ] || grep -qE '^>>> |FAILED' "$log"; then
        echo "error: InstallFullDB.sh $1 failed (see the lines above)" >&2
        exit 1
    fi
}
run_installer -World
run_installer -UpdateCore

count() { "${MYSQL[@]}" -N -e "SELECT COUNT(*) FROM \`$1\`.\`$2\`" 2>/dev/null || echo "missing"; }
echo
for db in "$REALM_DB" "$CHAR_DB" "$WORLD_DB" "$LOGS_DB"; do
    echo "$db: $("${MYSQL[@]}" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = '$db'") tables"
done
echo "creatures: $(count "$WORLD_DB" creature), gameobjects: $(count "$WORLD_DB" gameobject)," \
     "quests: $(count "$WORLD_DB" quest_template), realms: $(count "$REALM_DB" realmlist)"
echo "Done."
