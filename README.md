# zrtbc

Notes and tools for running [CMaNGOS-TBC](https://github.com/cmangos/mangos-tbc), a World of Warcraft:
The Burning Crusade 2.4.3 (build 8606) server emulator, with the [TBC-DB](https://github.com/cmangos/tbc-db)
content database, on Debian 13.

- [`docs/cmangos-tbc-debian13.md`](docs/cmangos-tbc-debian13.md): building the core natively on Debian 13
  with GCC 14 and MySQL 8.4, creating and filling the databases, extracting client data, configuring and
  starting `realmd` and `mangosd`, and connecting a client.
- [`tools/tbc/install.sh`](tools/tbc/install.sh): runs the guide's steps 1-8 in one go
  (`TBC_USER=you REALM_ADDRESS=192.168.x.x ./install.sh all` as root), or in two parts: `system` as root
  (packages, MySQL, databases), `server` as your user (clone, compile, databases, configuration).
- [`tools/tbc/install_databases.sh`](tools/tbc/install_databases.sh): fills the four empty databases, the
  realm, characters and logs databases from the core's `sql/base` and the world database with TBC-DB's
  `InstallFullDB.sh`, without its menus.
- [`tools/tbc/configure.sh`](tools/tbc/configure.sh): writes `mangosd.conf` and `realmd.conf` for a
  Linux install (database logins, absolute `DataDir` and `LogsDir`).
- [`tools/tbc/extract_client_data.sh`](tools/tbc/extract_client_data.sh): extracts dbc, maps, vmaps and
  mmaps from a 2.4.3 client into the server's `DataDir`, without questions.
- [`PATCHNOTES.md`](PATCHNOTES.md): every change to our scripts and patches, newest first, with what to do
  to pick it up.

The layout follows our BFA build, [zrbfacore](https://github.com/xxciv/zrbfacore), and our WotLK build,
[zrwotlk](https://github.com/xxciv/zrwotlk).
