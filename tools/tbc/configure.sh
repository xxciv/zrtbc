#!/usr/bin/env bash
# Write mangosd.conf and realmd.conf for a native Linux install of CMaNGOS-TBC.
#
# The shipped .conf.dist files log in as mangos/mangos, read client data from the folder
# mangosd is started in (DataDir = ".") and log to that folder too. This copies each
# .conf.dist to .conf and sets, in both files:
#   - the database logins (DB_HOST, DB_PORT, DB_USER, DB_PASS)
#   - LogsDir (absolute, created if missing)
# and in mangosd.conf also DataDir (absolute, created if missing). ahbot.conf and
# anticheat.conf are copied from their .dist files when the build installed them.
#
# Usage:
#   DB_USER=mangos DB_PASS='choose-a-password' ./configure.sh <server-prefix>
#   (optional: DB_HOST, DB_PORT, WORLD_DB, CHAR_DB, REALM_DB, LOGS_DB,
#    FORCE=1 to overwrite .conf files, ALLOW_ROOT=1 to run as root)
#
# <server-prefix> is CMAKE_INSTALL_PREFIX from the build (it has bin/ and etc/).
set -euo pipefail

PREFIX=$(realpath "${1:?usage: configure.sh <server-prefix>}")
DB_HOST=${DB_HOST:-127.0.0.1}
DB_PORT=${DB_PORT:-3306}
DB_USER=${DB_USER:?set DB_USER}
DB_PASS=${DB_PASS:?set DB_PASS}
WORLD_DB=${WORLD_DB:-tbcmangos}
CHAR_DB=${CHAR_DB:-tbccharacters}
REALM_DB=${REALM_DB:-tbcrealmd}
LOGS_DB=${LOGS_DB:-tbclogs}
ETC="$PREFIX/etc"
DATA="$PREFIX/data"
LOGS="$PREFIX/logs"

if [ "$(id -u)" = 0 ] && [ "${ALLOW_ROOT:-0}" != 1 ]; then
    echo "error: run this as the user that runs the servers, not root; the .conf files are made" >&2
    echo "       readable by their owner only (ALLOW_ROOT=1 if root really runs the servers)" >&2
    exit 1
fi
[ -f "$ETC/mangosd.conf.dist" ] || { echo "error: $ETC/mangosd.conf.dist not found (run make install first)" >&2; exit 1; }
[ -f "$ETC/realmd.conf.dist" ]  || { echo "error: $ETC/realmd.conf.dist not found (run make install first)" >&2; exit 1; }
case "$DB_PASS$DB_USER" in *[\;\"\#\&\\]*) echo "error: DB_USER/DB_PASS must not contain ; \" # & or \\" >&2; exit 1;; esac

mkdir -p "$DATA" "$LOGS"

# set_key <file> <key> <value>: replace the "Key = ..." line, keeping the file's layout
set_key() {
    grep -qE "^$2[[:space:]]*=" "$1" || { echo "error: $2 not found in $1" >&2; exit 1; }
    sed -i -E "s#^($2[[:space:]]*=).*#\1 \"$3\"#" "$1"
}

# db_info <database>: a connection string in the core's "host;port;user;password;database" form
db_info() { printf '%s;%s;%s;%s;%s' "$DB_HOST" "$DB_PORT" "$DB_USER" "$DB_PASS" "$1"; }

for service in mangosd realmd; do
    conf="$ETC/$service.conf"
    if [ -f "$conf" ] && [ "${FORCE:-0}" != "1" ]; then
        echo "keeping existing $conf (FORCE=1 overwrites it)"
        continue
    fi
    cp "$ETC/$service.conf.dist" "$conf"
    set_key "$conf" LoginDatabaseInfo "$(db_info "$REALM_DB")"
    set_key "$conf" LogsDir "$LOGS"
    if [ "$service" = mangosd ]; then
        set_key "$conf" WorldDatabaseInfo "$(db_info "$WORLD_DB")"
        set_key "$conf" CharacterDatabaseInfo "$(db_info "$CHAR_DB")"
        set_key "$conf" LogsDatabaseInfo "$(db_info "$LOGS_DB")"
        set_key "$conf" DataDir "$DATA"
    fi
    chmod 600 "$conf"
    echo "wrote $conf"
done

# Optional modules: their .conf only needs to exist; the defaults are fine to start with.
for module in ahbot anticheat; do
    if [ -f "$ETC/$module.conf.dist" ] && [ ! -f "$ETC/$module.conf" ]; then
        cp "$ETC/$module.conf.dist" "$ETC/$module.conf"
        echo "wrote $ETC/$module.conf"
    fi
done
echo "DataDir: $DATA (put dbc, maps, vmaps, mmaps and Cameras here)"
