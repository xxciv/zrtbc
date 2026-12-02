# Building CMaNGOS-TBC on Debian 13

Core: <https://github.com/cmangos/mangos-tbc>, branch `master` (GPL-2.0, The Burning Crusade 2.4.3,
client build 8606). Content database: <https://github.com/cmangos/tbc-db> (GPL-3.0).

This guide builds the core natively on a fresh Debian 13 (trixie) VM, creates and fills its four
databases, prepares client data and starts the servers. It follows upstream's
[Linux installation](https://github.com/cmangos/issues/wiki/Installation-Instructions) wiki page,
adapted where Debian 13 differs. The layout follows our
[BFA guide](https://github.com/xxciv/zrbfacore/blob/main/docs/bfa-havencore-debian13.md) and
[WotLK guide](https://github.com/xxciv/zrwotlk/blob/main/docs/trinitycore-335-debian13.md).

**The short way.** [`tools/tbc/install.sh`](../tools/tbc/install.sh) runs steps 1 to 8 below in
order. From a root shell (`su -`, with the dash):

```sh
apt-get install -y git
git clone https://github.com/xxciv/zrtbc.git /root/zrtbc
TBC_USER=yourname REALM_ADDRESS=192.168.x.x /root/zrtbc/tools/tbc/install.sh all
```

It asks for a MySQL root password (or reads `MYSQL_ROOT_PASSWORD`), installs packages and MySQL,
creates the databases, then continues as `yourname`: clones, compiles, fills the databases, writes
the `.conf` files and sets the realm address. Everything lands in `~yourname/tbc`. The generated
MySQL password for the server's `mangos` account is in `~yourname/tbc/.db-password`. Then do step 6
(client data) and step 8's first account. `install.sh --help` lists every setting. It is safe to run
again: databases that already hold tables and existing `.conf` files are left alone.

The sections below are what the script does, by hand.

**Where Debian 13 differs from upstream's page**

| Upstream says | On Debian 13 |
|---|---|
| `sudo apt-get install ...` | Debian 13 has no `sudo` unless you installed it. Use **`su -`**, not plain `su`: plain `su` keeps your user's `PATH`, which has no `/usr/sbin`, so `dpkg` stops with `'ldconfig' not found in PATH` (we hit this on the WotLK VM). |
| `libmysqlclient-dev`, `mysql-server` (or `default-libmysqlclient-dev`, MariaDB) | Debian 13 only packages MariaDB. This guide installs MySQL 8.4 LTS from Oracle's APT repository, like our BFA and WotLK servers (step 2). |
| `libboost-all-dev` | Works (Boost 1.83), but pulls in about 1 GB. The core asks for five Boost components (`program_options thread regex serialization filesystem`), so step 1 installs just those. |
| ICU isn't always in the package list | `CMakeLists.txt` requires ICU (`uc i18n data`) on Linux: install `libicu-dev`, or cmake stops with `Could NOT find ICU`. |
| CMake 3.16, GCC with C++20, Boost 1.70 | Debian 13 has CMake 3.31.6, GCC 14.2, Boost 1.83, OpenSSL 3.5, ICU 76. |
| `InstallFullDB.sh` menu, root login inside it | Step 5 creates the databases and user as MySQL root first, then runs `InstallFullDB.sh` without root in its scripted modes (`-World`, `-UpdateCore`), so no root password is written to a file. |
| New accounts with `account create name pass` | The `expansion` column defaults to 0 (classic): such an account can't make a Blood Elf or Draenei or enter Outland. Create accounts with a trailing `1` (step 8). |

## 0. VM sizing

| | Minimum | Comfortable |
|---|---|---|
| CPU | 2 cores | 4 cores or more |
| RAM | 4 GB (or 2 GB plus 2 GB swap) | 8 GB |
| Disk | 25 GB | 40 GB (source + build + databases + extracted client data) |

The compiler needs about 2 GB per job; `install.sh` picks the number of jobs from the CPUs and RAM
(`JOBS=` overrides it). Below that, the compiler gets killed (`c++: fatal error: Killed signal
terminated program cc1plus`); build with fewer jobs or add swap. Extracted client data with movement
maps takes about 4 GB.

## 1. Build tools and libraries

Packages are installed as root; everything else runs as your normal user. Upstream says never to
build or run the core as root.

```sh
su -
apt-get update
apt-get install -y git cmake make g++ tmux wget gnupg ca-certificates lsb-release xz-utils gzip openssl \
  libssl-dev libbz2-dev libreadline-dev libncurses-dev zlib1g-dev libicu-dev \
  libboost-dev libboost-program-options-dev libboost-thread-dev libboost-regex-dev \
  libboost-serialization-dev libboost-filesystem-dev
```

The core links Boost statically (`Boost_USE_STATIC_LIBS ON`); Debian's `-dev` packages include the
static libraries, so nothing else is needed. GCC 14 is Debian's default compiler and builds the core
as it is. `libmysqlclient-dev` comes in step 2.

## 2. MySQL 8.4 LTS (not MariaDB)

Still as root (`su -`):

```sh
wget https://dev.mysql.com/get/mysql-apt-config_0.8.36-1_all.deb -O /tmp/mysql-apt-config_all.deb
echo "mysql-apt-config mysql-apt-config/select-server select mysql-8.4-lts" | debconf-set-selections
DEBIAN_FRONTEND=noninteractive dpkg -i /tmp/mysql-apt-config_all.deb
apt-get update
apt-get install -y mysql-server libmysqlclient-dev
```

For the newest `mysql-apt-config` version, check <https://dev.mysql.com/downloads/repo/apt/>.
`apt-get update` should now list a `repo.mysql.com` line. If it doesn't, the `dpkg` step failed; the
usual reason is a root shell from plain `su`. The `mysql-server` install asks for a MySQL root
password; remember it. (`install.sh` answers both questions itself.)

Server settings for the big world import, the same values as our BFA and WotLK servers:

```sh
tee /etc/mysql/mysql.conf.d/tbc.cnf <<'EOF'
[mysqld]
max_allowed_packet   = 1G
wait_timeout         = 28800
character-set-server = utf8mb4
collation-server     = utf8mb4_unicode_ci
EOF
systemctl restart mysql
```

### The databases and their user

CMaNGOS-TBC uses four databases: `tbcmangos` (world), `tbccharacters`, `tbcrealmd` (accounts and
realm list) and `tbclogs`. Upstream's `sql/create/db_create_mysql.sql` creates them and a `mangos`
user with the password `mangos`. Use your own password instead. Still as root:

```sh
P='choose-a-password'
mysql -u root -p <<EOF
CREATE DATABASE tbcmangos     DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE DATABASE tbccharacters DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE DATABASE tbcrealmd     DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE DATABASE tbclogs       DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE USER 'mangos'@'localhost' IDENTIFIED BY '$P';
GRANT INDEX, SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES,
      EXECUTE, ALTER ROUTINE, CREATE ROUTINE ON tbcmangos.* TO 'mangos'@'localhost';
GRANT INDEX, SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES
      ON tbccharacters.* TO 'mangos'@'localhost';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES
      ON tbcrealmd.* TO 'mangos'@'localhost';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, ALTER, LOCK TABLES, CREATE TEMPORARY TABLES
      ON tbclogs.* TO 'mangos'@'localhost';
EOF
exit   # back to your normal user
```

These are upstream's grants plus the routine rights TBC-DB's installer adds on the world database.
Use a password without spaces, quotes, `$`, `` ` `` or `\`: TBC-DB's installer keeps it in a shell file.
The `utf8` character set is upstream's; MySQL 8.4 prints a warning that it is an alias for `utf8mb3`,
which is harmless.

### Optional: MySQL access from another PC

As on the WotLK server: `echo "bind-address = 0.0.0.0" >> /etc/mysql/mysql.conf.d/tbc.cnf`, restart
MySQL, and add an account for that PC's address only, with rights on the four `tbc*` databases:

```sh
mysql -u root -p -e "CREATE USER 'mangos'@'192.168.4.127' IDENTIFIED BY 'a-strong-password';
  GRANT ALL PRIVILEGES ON \`tbc%\`.* TO 'mangos'@'192.168.4.127';"
```

Avoid `'root'@'%'`. If the VM has a firewall, open TCP 3306 for that address only.

## 3. Source

As your normal user:

```sh
mkdir -p ~/tbc && cd ~/tbc
git clone https://github.com/cmangos/mangos-tbc.git source
git clone https://github.com/cmangos/tbc-db.git db
git clone https://github.com/xxciv/zrtbc.git tools-repo
```

`master` is upstream's only branch for TBC. `tbc-db` is the content (world) database; its
`InstallFullDB.sh` is matched to the core's `master`, so keep the two up to date together (step 10).

### Our patches

Our own changes to the core will live in this repository under `tools/tbc`, listed in order in
`tools/tbc/series`, which `install.sh` applies before compiling. There are none yet; the zrbfacore and
zrwotlk features (DungeonScale, `.zrxp rate`, solo dungeon finder) are candidates to port. By hand:

```sh
cd ~/tbc/source
git apply ../tools-repo/tools/tbc/<name>.patch     # in the order tools/tbc/series lists
```

## 4. Configure and compile

```sh
cd ~/tbc/source
cmake -S . -B build \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX=$HOME/tbc/server \
  -DBUILD_EXTRACTORS=ON
cmake --build build -j"$(nproc)"
cmake --install build
```

Run the compile inside `tmux` so it survives a dropped SSH session. If the machine runs out of
memory, use fewer jobs (`-j2`, or `-j1`).

Options used here, from `cmake/options.cmake`:

| Option | Meaning |
|---|---|
| `-DCMAKE_INSTALL_PREFIX=$HOME/tbc/server` | where the install puts `bin/` and `etc/` |
| `-DBUILD_EXTRACTORS=ON` | also build the client-data tools (`ad`, `vmap_extractor`, `vmap_assembler`, `MoveMapGen`) into `bin/tools`. Default OFF. |
| `-DCMAKE_BUILD_TYPE=RelWithDebInfo` | optimized, with debug information for crash backtraces |
| `-DBUILD_AHBOT=ON` | optional: the auction house bot (then `AHBOT=YES` for step 5, and `etc/ahbot.conf`) |
| `-DBUILD_PLAYERBOTS=ON` | optional: the playerbots module (downloaded at configure time) |
| `-DPCH=ON` | the default: precompiled headers, a faster build |

Afterwards `~/tbc/server/bin` holds `mangosd` (the world server) and `realmd` (the login server),
`~/tbc/server/bin/tools` the extractors, and `~/tbc/server/etc` holds `mangosd.conf.dist`,
`realmd.conf.dist` and `anticheat.conf.dist`.

## 5. Databases

[`tools/tbc/install_databases.sh`](../tools/tbc/install_databases.sh) fills the four empty databases:
`tbcrealmd`, `tbccharacters` and `tbclogs` from the core's `sql/base`, and `tbcmangos` with TBC-DB's
own installer, which loads the full world dump, TBC-DB's updates, the core's `sql/updates`, the dbc
and ScriptDev2 data, and ACID (creature AI). It writes the `InstallFullDB.config` that installer reads,
with the `mangos` account from step 2 and `FORCE_WAIT="NO"`, then runs `InstallFullDB.sh -World` and
`InstallFullDB.sh -UpdateCore`:

```sh
DB_USER=mangos DB_PASS='choose-a-password' \
  ~/tbc/tools-repo/tools/tbc/install_databases.sh ~/tbc/source ~/tbc/db
```

It refuses to touch any of the four databases that already holds tables, stops on the first SQL
error, and prints the table and row counts at the end.

Unlike TrinityCore, `mangosd` does not apply `sql/updates` itself: it checks at start that each
database has the version it expects, and stops with "You must apply all updates after [A] to [B]"
(in `DBErrors.log`) when one is behind. After a `git pull` (step 10), apply new updates with `InstallFullDB.sh -UpdateCore`.

## 6. Client data

The server needs `dbc`, `maps`, `vmaps` and (optionally, but creatures path badly without them)
`mmaps` extracted from a **2.4.3 (8606)** client. Copy the client to the VM (the folder with
`WoW.exe` and `Data/`), then:

```sh
~/tbc/tools-repo/tools/tbc/extract_client_data.sh ~/wow-243-client ~/tbc/server
```

[`extract_client_data.sh`](../tools/tbc/extract_client_data.sh) runs upstream's
`contrib/extractor_scripts/ExtractResources.sh` in its "extract everything" mode with the extractors
from step 4, writes into `~/tbc/server/data` (the `DataDir` step 7 sets) and removes the intermediate
`Buildings/` folder. The movement maps take hours; run it inside `tmux`. `THREADS=2` limits the threads
`MoveMapGen` uses.

To extract on another machine instead (a Windows PC with the client), use upstream's Windows tools
or a build of the extractors there, and copy the four folders to `~/tbc/server/data` on the VM.

## 7. Configuration and first start

[`tools/tbc/configure.sh`](../tools/tbc/configure.sh) writes `mangosd.conf` and `realmd.conf` from the
templates. The templates log in as `mangos`/`mangos` and read client data and write logs in the folder
`mangosd` is started from. The script sets the four database logins, an absolute `DataDir` and an
absolute `LogsDir`, makes both files readable by their owner only, and copies `anticheat.conf` (and
`ahbot.conf`, when built) from their templates:

```sh
DB_USER=mangos DB_PASS='choose-a-password' ~/tbc/tools-repo/tools/tbc/configure.sh ~/tbc/server
```

Run it as the user that runs the servers, not root. It keeps existing `.conf` files unless you pass
`FORCE=1`. Everything else stays at upstream's defaults: `Expansion = 1` (TBC content), rates 1,
`GameType = 1` (PvP realm).

Start `mangosd` once on its own, in `tmux`:

```sh
cd ~/tbc/server/bin
./mangosd
```

It checks the database versions, prints `Using World DB: TBC-DB 1.11.0 'Vengeance One: A Cmangos
Story'` and `Using DataDir /home/<you>/tbc/server/data/`, then loads the world and opens its console
(`mangos>`). If it exits early, read `~/tbc/server/logs/Server.log` and `DBErrors.log`: "You must apply
all updates after [A] to [B]" means a database is behind the core (step 5, `-UpdateCore`);
`Correct *.map files not found in path '.../data/maps'` means client data is missing or `DataDir` is
wrong (step 6).

Upstream also installs `run-mangosd` and `run-realmd` in `bin/`, restart loops that need `screen`;
the `tmux` loop in step 8 does the same.

## 8. Realm address, ports and the first account

The realm list ships with the name `MaNGOS` at `127.0.0.1`. For clients on other machines, set the VM's
LAN address (`install.sh` does this from `REALM_ADDRESS` and `REALM_NAME`):

```sh
mysql -u mangos -p tbcrealmd -e "UPDATE realmlist SET name = 'zrtbc', address = '192.168.x.x' WHERE id = 1;"
```

`realmd` reads the realm list every 20 seconds (`RealmsStateUpdateDelay`), so no restart is needed. Start both servers, each in
its own `tmux` window:

```sh
cd ~/tbc/server/bin
./realmd
./mangosd
```

At the `mangosd` console, create an account with TBC enabled and make it a GM:

```
account create myname mypassword 1
account set gmlevel myname 3
```

The `1` at the end of `account create` is the expansion (0 classic, 1 The Burning Crusade). An account
made without it can be fixed with `account set addon myname 1`.

Open these TCP ports if the VM has a firewall:

| Port | Server | Use |
|---|---|---|
| 3724 | realmd | login and realm list |
| 8085 | mangosd | character select and entering the world |

To keep `mangosd` running after a crash or a `.server restart`, start it from a loop inside `tmux`:

```sh
cd ~/tbc/server/bin
while true; do ./mangosd; echo "mangosd exited ($?), restarting in 10s (Ctrl-C to stop)"; sleep 10; done
```

## 9. Client

A 2.4.3 (8606) client needs no launcher. Point it at the server in `realmlist.wtf` (in the client's
folder, or `Data/enUS/realmlist.wtf` for your client's locale):

```
set realmlist 192.168.x.x
```

## 10. Updating

```sh
cd ~/tbc/source && git pull
cd ~/tbc/db && git pull
cd ~/tbc/source
cmake --build build -j"$(nproc)" && cmake --install build
cd ~/tbc/db && ./InstallFullDB.sh -UpdateCore
```

`cmake --install` doesn't overwrite your `.conf` files, only the `.conf.dist` templates; compare the two
after an update for new settings. `-UpdateCore` applies the core's new `sql/updates` to all four
databases. A new TBC-DB release (a new file in `db/Full_DB`) needs a fresh world database: back it up
(`InstallFullDB.sh -Backup`), then run `InstallFullDB.sh` and pick the world install from its menu.
If our patches block a `git pull`, `git stash`, pull, then `git stash pop`.

## 11. Status

| Step | State |
|---|---|
| 1-2: packages, MySQL 8.4 from Oracle's repository | not run yet: Debian's and Oracle's package servers aren't reachable from our build machine. Same commands and package names as the WotLK guide, which were verified on a Debian 13 VM, plus `libicu-dev`, `libboost-thread-dev` and `libboost-serialization-dev`. |
| 3-5, 7: source, compile, databases, configuration, first start | verified 2026-12-01 with `install.sh server` against mangos-tbc `cedce34` and tbc-db `0111f4d` (both 2026-12-01), on an Ubuntu 24.04 host with Debian 13's compiler and Boost (GCC 14.2, Boost 1.83; CMake 3.28, ICU 74) and MySQL 8.0.46. Clean build with the extractors in about 20 minutes on 4 cores, no errors. Databases: TBC-DB 1.11.0 plus 90 updates, ACID and all core updates, no errors (`tbcmangos` 184 tables, 109,407 creatures, 72,228 gameobjects, 6,599 quests). `realmd` starts and lists the realm; `mangosd` passes its database checks and stops at the missing client data, as expected. CMake warns that the host's OpenSSL 3.0 is old; Debian 13's 3.5 is current. |
| 6: client data | not run: needs a 2.4.3 client |
| 8-9: login and entering the world | not run yet |
