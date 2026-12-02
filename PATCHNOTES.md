# Patch notes

Newest first. Each entry says what changed, the exact values and files it touches, and what you need
to do to pick it up (rebuild, restart, run SQL). Patches will live in `tools/tbc`, listed in order in
`tools/tbc/series`, and are applied to `~/tbc/source` by `install.sh` (guide step 3).

## 2026-12-01 (Install kit for Debian 13)

### Tools: one-step installer
- **Asked** (Four, 2026-12-01): "reference the install script and the patch notes for zrbfacore, and proceed to use this project space to create the same for CMaNGOS-TBC, preferably using Debian 13".
- **Changed** (`tools/tbc/install.sh`, new): runs the guide's steps 1-8. `system` (root): build packages including `libicu-dev` (the core's CMake requires ICU on Linux) and the five Boost components it asks for; MySQL 8.4 LTS from Oracle's APT repository (`mysql-apt-config` 0.8.36-1, server series and root password preseeded, so no dialogs); `/etc/mysql/mysql.conf.d/tbc.cnf` (`max_allowed_packet = 1G`, `wait_timeout = 28800`, utf8mb4, as on our BFA and WotLK servers); the databases `tbcmangos`, `tbccharacters`, `tbcrealmd`, `tbclogs` and the `mangos@localhost` user with upstream's grants. `server` (your user): clones mangos-tbc and tbc-db into `~/tbc/source` and `~/tbc/db`, applies `tools/tbc/series`, builds `RelWithDebInfo` with the extractors into `~/tbc/server`, fills the databases, writes the `.conf` files, sets realm 1's name and address. `all` (root): both, the second as `TBC_USER`, with a generated `mangos` password saved in `~/tbc/.db-password`. Reruns leave filled databases, `.conf` files and the realm list alone (the realm list changes again only when `REALM_ADDRESS` or `REALM_NAME` is given).
- **Changed** (`tools/tbc/install_databases.sh`, new): realmd, characters and logs from the core's `sql/base`; the world database with TBC-DB's `InstallFullDB.sh -World` and `-UpdateCore`, from an `InstallFullDB.config` it writes (`FORCE_WAIT="NO"`, no root login). Refuses databases that already hold tables; stops on any `FAILED` line from the installer.
- **Changed** (`tools/tbc/configure.sh`, new): `mangosd.conf` and `realmd.conf` from their templates with the four database logins, absolute `DataDir` (`~/tbc/server/data`) and `LogsDir` (`~/tbc/server/logs`), mode 600; copies `anticheat.conf` (and `ahbot.conf` when built).
- **Changed** (`tools/tbc/extract_client_data.sh`, new): runs upstream's `ExtractResources.sh` in its extract-everything mode with the built extractors, into `DataDir`; `THREADS` limits MoveMapGen.
- **Status:** `install.sh server` verified 2026-12-01 against mangos-tbc `cedce34` and tbc-db `0111f4d` with GCC 14.2 and Boost 1.83 (Debian 13's versions) and MySQL 8.0.46: clean build in about 20 minutes on 4 cores, TBC-DB 1.11.0 with 90 updates, ACID and all core updates imported without an error, `realmd` up with the realm listed, `mangosd` through its database checks to the missing client data. Not run yet: the `system` step on a real Debian 13 VM (Debian's and Oracle's package servers weren't reachable from the test machine), client data extraction, logging in with a 2.4.3 client.
- **Pick up:** new install: guide, "The short way".

### Docs: CMaNGOS-TBC on Debian 13
- **Changed** (`docs/cmangos-tbc-debian13.md`, new): the guide, laid out like the BFA and WotLK guides (VM sizing, packages, MySQL 8.4, source, compile, databases, client data, configuration, realm and first account, client, updating, status), with a table of where Debian 13 differs from upstream's instructions.
- **Found** (while writing it): `account create name pass` makes a classic account (`expansion` defaults to 0), which can't create a Blood Elf or Draenei or enter Outland. The guide creates accounts with `account create name pass 1`; `account set addon name 1` fixes an existing one.
