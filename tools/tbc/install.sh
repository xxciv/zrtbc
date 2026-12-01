#!/usr/bin/env bash
# Install a CMaNGOS-TBC (2.4.3, client build 8606) server on Debian 13 (trixie), from a fresh VM
# to servers that are ready to start. The guide (docs/cmangos-tbc-debian13.md) explains every
# step; this script runs them in order.
#
# Two parts, because packages need root and the server must not run as root:
#
#   system  (as root)       build tools and libraries, MySQL 8.4 LTS from Oracle's APT repository,
#                           MySQL settings, the four databases and their "mangos" user
#   server  (as your user)  clone mangos-tbc and tbc-db, apply our patches, compile and install,
#                           fill the databases, write mangosd.conf and realmd.conf, set the realm
#                           address
#   all     (as root)       both: "system", then "server" as TBC_USER
#
# Quick start, from a root shell (su -, with the dash):
#
#   TBC_USER=four REALM_ADDRESS=192.168.x.x ./install.sh all
#
# Settings (environment variables):
#   TBC_USER             all: the Linux user that builds and runs the servers (required)
#   TBC_HOME             where everything goes (default ~/tbc of that user): source/, db/, server/
#   MYSQL_ROOT_PASSWORD  MySQL root password. A fresh MySQL install gets it as its root password;
#                        an existing one is logged in with it. Asked for when unset.
#   DB_USER, DB_PASS     the server's MySQL account (default mangos / generated). "all" generates
#                        a password when DB_PASS is unset and saves it in $TBC_HOME/.db-password;
#                        "server" on its own reads it from there when DB_PASS is unset.
#   REALM_ADDRESS        the VM's LAN address for the realm list (default 127.0.0.1). The realm list
#                        is only changed on a fresh install or when REALM_ADDRESS/REALM_NAME is set.
#   REALM_NAME           the realm's name in the realm list (default "zrtbc")
#   JOBS                 compile jobs (default: number of CPUs, fewer if RAM is short)
#   BUILD_EXTRACTORS     1 (default) builds ad, vmap_extractor, vmap_assembler and MoveMapGen
#   AHBOT                1 builds the auction house bot and loads its SQL (default 0)
#   PLAYERBOTS           1 builds the playerbots module (default 0)
#   CORE_REPO, CORE_REF  mangos-tbc repository and branch/commit (default cmangos master)
#   DB_REPO, DB_REF      tbc-db repository and branch/commit (default cmangos master)
#   MYSQL_APT_CONFIG     version of Oracle's mysql-apt-config package (default 0.8.36-1)
#
# Safe to run again: packages are skipped when installed, clones are updated instead of
# recreated, databases that already hold tables are left alone, .conf files are kept.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
STEP=${1:-}
DB_USER=${DB_USER:-mangos}
WORLD_DB=tbcmangos CHAR_DB=tbccharacters REALM_DB=tbcrealmd LOGS_DB=tbclogs
CORE_REPO=${CORE_REPO:-https://github.com/cmangos/mangos-tbc.git}
CORE_REF=${CORE_REF:-master}
DB_REPO=${DB_REPO:-https://github.com/cmangos/tbc-db.git}
DB_REF=${DB_REF:-master}
MYSQL_APT_CONFIG=${MYSQL_APT_CONFIG:-0.8.36-1}
BUILD_EXTRACTORS=${BUILD_EXTRACTORS:-1}
AHBOT=${AHBOT:-0}
PLAYERBOTS=${PLAYERBOTS:-0}
# The realm list is only changed on a fresh install, or when one of these is given.
REALM_SET=0
REALM_ADDRESS_IN=${REALM_ADDRESS:-} REALM_NAME_IN=${REALM_NAME:-}
REALM_ADDRESS=${REALM_ADDRESS:-127.0.0.1}
REALM_NAME=${REALM_NAME:-zrtbc}

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die()  { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit "${1:-0}"; }

case "$DB_USER$REALM_NAME" in *[\'\"\;\`\\]*) die "DB_USER and REALM_NAME must not contain quotes, ; or \\";; esac
[[ "$REALM_ADDRESS" =~ ^[A-Za-z0-9.:-]+$ ]] || die "REALM_ADDRESS must be an address or host name"

# ---------------------------------------------------------------------------------------------
# system: as root
# ---------------------------------------------------------------------------------------------

mysql_root() { MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-}" mysql -u root "$@"; }

start_mysql() {
    if [ -d /run/systemd/system ]; then
        systemctl enable --now mysql >/dev/null 2>&1 || true
        systemctl restart mysql
    else
        # no systemd (a container): start the server by hand
        service mysql restart >/dev/null 2>&1 || {
            install -d -o mysql -g mysql /var/run/mysqld
            (mysqld_safe >/dev/null 2>&1 &)
        }
    fi
    for _ in $(seq 60); do mysqladmin ping --silent 2>/dev/null && return; sleep 1; done
    die "MySQL didn't start; see /var/log/mysql/error.log"
}

step_system() {
    [ "$(id -u)" = 0 ] || die "the system step needs root: run 'su -' (with the dash) first"
    [ -n "${DB_PASS:-}" ] || die "set DB_PASS, the password for the $DB_USER MySQL user"
    if ! grep -q '^VERSION_CODENAME=trixie' /etc/os-release 2>/dev/null; then
        echo "warning: this isn't Debian 13 (trixie); package names may differ" >&2
    fi

    say "Build tools and libraries"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y git cmake make g++ tmux wget gnupg ca-certificates lsb-release \
        xz-utils gzip openssl \
        libssl-dev libbz2-dev libreadline-dev libncurses-dev zlib1g-dev libicu-dev \
        libboost-dev libboost-program-options-dev libboost-thread-dev libboost-regex-dev \
        libboost-serialization-dev libboost-filesystem-dev

    say "MySQL 8.4 LTS from Oracle's APT repository"
    if dpkg -s mariadb-server >/dev/null 2>&1; then
        die "MariaDB is installed; this guide uses MySQL 8.4 (remove mariadb-server first, or create the databases yourself and run the server step)"
    fi
    if ! dpkg -s mysql-server >/dev/null 2>&1; then
        if [ -z "${MYSQL_ROOT_PASSWORD:-}" ]; then
            read -r -s -p "Choose a MySQL root password: " MYSQL_ROOT_PASSWORD; echo
            [ -n "$MYSQL_ROOT_PASSWORD" ] || die "MYSQL_ROOT_PASSWORD is empty"
        fi
        if ! dpkg -s mysql-apt-config >/dev/null 2>&1; then
            wget -q "https://dev.mysql.com/get/mysql-apt-config_${MYSQL_APT_CONFIG}_all.deb" -O /tmp/mysql-apt-config.deb
            echo "mysql-apt-config mysql-apt-config/select-server select mysql-8.4-lts" | debconf-set-selections
            dpkg -i /tmp/mysql-apt-config.deb
            rm -f /tmp/mysql-apt-config.deb
            apt-get update
        fi
        apt-cache policy mysql-server | grep -q repo.mysql.com \
            || die "apt has no mysql-server from repo.mysql.com; the mysql-apt-config step failed"
        debconf-set-selections <<EOF
mysql-community-server mysql-community-server/root-pass password $MYSQL_ROOT_PASSWORD
mysql-community-server mysql-community-server/re-root-pass password $MYSQL_ROOT_PASSWORD
EOF
        apt-get install -y mysql-server libmysqlclient-dev
    else
        apt-get install -y libmysqlclient-dev
    fi

    # Settings for the big world import, the same values as our BFA and WotLK servers.
    cat > /etc/mysql/mysql.conf.d/tbc.cnf <<'EOF'
[mysqld]
max_allowed_packet   = 1G
wait_timeout         = 28800
character-set-server = utf8mb4
collation-server     = utf8mb4_unicode_ci
EOF
    start_mysql

    if ! mysql_root -e ';' 2>/dev/null; then
        read -r -s -p "MySQL root password: " MYSQL_ROOT_PASSWORD; echo
        mysql_root -e ';' || die "can't log in to MySQL as root"
    fi

    say "Databases and the $DB_USER user"
    local db sql=""
    for db in "$WORLD_DB" "$CHAR_DB" "$REALM_DB" "$LOGS_DB"; do
        sql+="CREATE DATABASE IF NOT EXISTS \`$db\` DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;"
    done
    # Same rights as the core's sql/create/db_create_mysql.sql and TBC-DB's installer
    # (which also adds the routine rights on the world database).
    local pw=${DB_PASS//\'/\'\'}
    sql+="CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$pw';"
    sql+="ALTER USER '$DB_USER'@'localhost' IDENTIFIED BY '$pw';"
    sql+="GRANT INDEX, SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES, EXECUTE, ALTER ROUTINE, CREATE ROUTINE ON \`$WORLD_DB\`.* TO '$DB_USER'@'localhost';"
    sql+="GRANT INDEX, SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES ON \`$CHAR_DB\`.* TO '$DB_USER'@'localhost';"
    sql+="GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES ON \`$REALM_DB\`.* TO '$DB_USER'@'localhost';"
    sql+="GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES ON \`$LOGS_DB\`.* TO '$DB_USER'@'localhost';"
    mysql_root -e "$sql"
    echo "databases $WORLD_DB, $CHAR_DB, $REALM_DB, $LOGS_DB and user $DB_USER@localhost are ready"
}

# ---------------------------------------------------------------------------------------------
# server: as the user that runs the servers
# ---------------------------------------------------------------------------------------------

# clone_or_update <repo> <ref> <dir>
clone_or_update() {
    if [ -d "$3/.git" ]; then
        git -C "$3" fetch --quiet origin "$2"
        if [ -n "$(git -C "$3" status --porcelain --untracked-files=no)" ]; then
            echo "$3 has local changes (our patches); leaving it at $(git -C "$3" rev-parse --short HEAD)"
        else
            git -C "$3" checkout --quiet --detach FETCH_HEAD
        fi
    else
        git clone --quiet "$1" "$3"
        git -C "$3" checkout --quiet "$2"
    fi
    echo "$3: $(git -C "$3" log -1 --format='%h %cs %s')"
}

# apply_patches <source-dir>: tools/tbc/series lists our patches in order (one per line, # comments)
apply_patches() {
    local series="$SCRIPT_DIR/series" p
    [ -f "$series" ] || return 0
    while read -r p; do
        p=${p%%#*}; p=${p//[[:space:]]/}
        [ -n "$p" ] || continue
        if git -C "$1" apply --check -R "$SCRIPT_DIR/$p" 2>/dev/null; then
            echo "already applied: $p"
        else
            git -C "$1" apply "$SCRIPT_DIR/$p"
            echo "applied: $p"
        fi
    done < "$series"
}

default_jobs() {
    # about 2 GB of RAM per compile job; never more jobs than CPUs
    local cpus mem_gb
    cpus=$(nproc)
    mem_gb=$(awk '/MemTotal/ {print int($2 / 1024 / 1024)}' /proc/meminfo)
    local by_mem=$(( mem_gb / 2 )); [ "$by_mem" -ge 1 ] || by_mem=1
    echo $(( cpus < by_mem ? cpus : by_mem ))
}

step_server() {
    [ "$(id -u)" != 0 ] || die "run the server step as your normal user, not root (upstream: never build or run the core as root)"
    TBC_HOME=${TBC_HOME:-$HOME/tbc}
    local src="$TBC_HOME/source" db="$TBC_HOME/db" prefix="$TBC_HOME/server"
    mkdir -p "$TBC_HOME"
    if [ -z "${DB_PASS:-}" ]; then
        [ -f "$TBC_HOME/.db-password" ] || die "set DB_PASS (the $DB_USER MySQL password from the system step)"
        DB_PASS=$(cat "$TBC_HOME/.db-password")
    fi

    say "Source: mangos-tbc ($CORE_REF) and tbc-db ($DB_REF)"
    clone_or_update "$CORE_REPO" "$CORE_REF" "$src"
    clone_or_update "$DB_REPO" "$DB_REF" "$db"
    apply_patches "$src"

    say "Configure and compile (${JOBS:=$(default_jobs)} jobs; this takes a while)"
    local onoff=(OFF ON)
    cmake -S "$src" -B "$src/build" \
        -DCMAKE_BUILD_TYPE=RelWithDebInfo \
        -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DBUILD_EXTRACTORS="${onoff[$BUILD_EXTRACTORS]}" \
        -DBUILD_AHBOT="${onoff[$AHBOT]}" \
        -DBUILD_PLAYERBOTS="${onoff[$PLAYERBOTS]}"
    cmake --build "$src/build" -j"$JOBS"
    cmake --install "$src/build"

    say "Databases"
    local yesno=(NO YES) tables
    tables=$(MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" -N -e \
        "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema IN ('$WORLD_DB','$CHAR_DB','$REALM_DB','$LOGS_DB')")
    if [ "$tables" = 0 ]; then
        REALM_SET=1    # fresh databases: write name and address, defaults included
        DB_USER="$DB_USER" DB_PASS="$DB_PASS" AHBOT="${yesno[$AHBOT]}" \
            "$SCRIPT_DIR/install_databases.sh" "$src" "$db"
    else
        echo "the databases already hold $tables tables; leaving them alone (for new core updates"
        echo "after a pull: cd $db && ./InstallFullDB.sh -UpdateCore, guide section 10)"
    fi

    say "Configuration"
    DB_USER="$DB_USER" DB_PASS="$DB_PASS" "$SCRIPT_DIR/configure.sh" "$prefix"
    # The realm list ships with 127.0.0.1 and the name "MaNGOS".
    # On a fresh install both are set (defaults included); later, only the ones given.
    local set=()
    [ "$REALM_SET" != 1 ] && [ -z "$REALM_NAME_IN" ] || set+=("name = '$REALM_NAME'")
    [ "$REALM_SET" != 1 ] && [ -z "$REALM_ADDRESS_IN" ] || set+=("address = '$REALM_ADDRESS'")
    if [ "${#set[@]}" -gt 0 ]; then
        MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" "$REALM_DB" -e \
            "UPDATE realmlist SET $(IFS=,; echo "${set[*]}") WHERE id = 1;"
    fi
    MYSQL_PWD="$DB_PASS" mysql -u"$DB_USER" "$REALM_DB" -N -e \
        "SELECT CONCAT('realm 1: ', name, ' at ', address, ':', port) FROM realmlist WHERE id = 1;"

    say "Done"
    cat <<EOF
Installed to $prefix.

Next (guide sections 6-8):
  1. Client data from a 2.4.3 (8606) client into $prefix/data:
       $SCRIPT_DIR/extract_client_data.sh <client-folder> $prefix
  2. Start the servers, each in its own tmux window:
       cd $prefix/bin && ./realmd
       cd $prefix/bin && ./mangosd
  3. At the mangosd console, make an account with TBC enabled (the 1 at the end) and a GM:
       account create myname mypassword 1
       account set gmlevel myname 3
  4. In the client, Data/enUS/realmlist.wtf: set realmlist $REALM_ADDRESS
EOF
}

# ---------------------------------------------------------------------------------------------

case "$STEP" in
    system)
        step_system ;;
    server)
        step_server ;;
    all)
        [ "$(id -u)" = 0 ] || die "'all' needs root (su -); it runs the server step as TBC_USER"
        [ -n "${TBC_USER:-}" ] || die "set TBC_USER to the Linux user that builds and runs the servers"
        id "$TBC_USER" >/dev/null 2>&1 || die "no such user: $TBC_USER"
        user_home=$(getent passwd "$TBC_USER" | cut -d: -f6)
        TBC_HOME=${TBC_HOME:-$user_home/tbc}
        if [ -z "${DB_PASS:-}" ]; then
            if [ -f "$TBC_HOME/.db-password" ]; then
                DB_PASS=$(cat "$TBC_HOME/.db-password")
            else
                DB_PASS=$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | head -c 20)
            fi
        fi
        install -d -o "$TBC_USER" -g "$(id -gn "$TBC_USER")" "$TBC_HOME"
        (umask 077; printf '%s\n' "$DB_PASS" > "$TBC_HOME/.db-password")
        chown "$TBC_USER": "$TBC_HOME/.db-password"
        export DB_PASS
        step_system
        # The user needs to read the scripts (this copy may sit in /root): run them from a copy
        # in TBC_HOME, which stays there for later use (extract_client_data.sh, configure.sh).
        tools="$TBC_HOME/tools"
        mkdir -p "$tools"
        cp -r "$SCRIPT_DIR/." "$tools/"
        chown -R "$TBC_USER": "$tools"
        say "Continuing as $TBC_USER"
        # Without -l, runuser keeps the environment (settings above) and sets HOME to the user's.
        TBC_HOME="$TBC_HOME" DB_USER="$DB_USER" REALM_ADDRESS="$REALM_ADDRESS_IN" REALM_NAME="$REALM_NAME_IN" \
            runuser -u "$TBC_USER" -- bash -c 'cd ~ && exec bash "$0" server' "$tools/install.sh"
        echo "The $DB_USER MySQL password is in $TBC_HOME/.db-password (readable by $TBC_USER only)."
        ;;
    -h|--help|help) usage ;;
    *) usage 1 ;;
esac
