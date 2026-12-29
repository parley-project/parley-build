# Packaging

Pre-built Parley applications: plain archives, installers with their own Java runtime, native
binaries, built from the whole of Parley. The workflow
`.github/workflows/preview.yml` runs these scripts on Linux (x86-64, ARM64), macOS (Apple
silicon, Intel) and Windows, and puts the files on the pre-release `v2.0.0-preview`.

| Application | Plain archive | Installers (own Java runtime) | Native (GraalVM) |
|---|---|---|---|
| fsh (with fshdb in the installers) | `fsh-V.zip`, `.tar.gz` | fsh's own, commands only: `.deb`, `.rpm`, `.pkg`, `.msi`, and `fsh-V-PLATFORM-ARCH-jvm.tar.gz` | `fsh-V-PLATFORM-ARCH.tar.gz` (`.zip`), with the terminal browser built in |
| Fsh Studio (`fshstudio`; Swing) | `fshstudio-V.zip`, `.tar.gz` | `.deb`, `.rpm`, `.dmg`, `.msi` | `fshstudio-V-PLATFORM-ARCH-native.tar.gz` (`.zip`) |
| parley-files-viewer (Swing) | `parley-files-viewer-V-PLATFORM-ARCH.zip`, `.tar.gz` | `.deb`, `.rpm`, `.dmg`, `.msi` | `parley-files-viewer-V-PLATFORM-ARCH-native.tar.gz` (`.zip`) |
| parley-files-viewer-tui (`pfv`; fsh has the same browser built in) | `parley-files-viewer-tui-V.zip`, `.tar.gz` | `.deb`, `.rpm`, `.pkg`, `.msi` | (part of fsh, native too) |
| parley-ssh (`pssh`, the SSH client) | `parley-ssh-V.zip`, `.tar.gz` | `.deb`, `.rpm`, `.pkg`, `.msi` | |
| Parley SQL (`parley-sql`; Swing) | `parley-sql-V.zip`, `.tar.gz` | `.deb`, `.rpm`, `.dmg`, `.msi` | |

Every file has a `.sha256` beside it. Nothing is signed or notarized. The window applications' plain archives are made on each platform
(they were when the JavaFX versions were in them, and still are); the others' once, on
Linux x86-64. The Linux packages' file names have `-` where their versions have `~`
(`fsh_2.0.0-preview.20261024_amd64.deb` is version `2.0.0~preview.20261024`).

## What the installers install

- **Linux** (`.deb`, `.rpm`): `/opt/parley/NAME` (`bin`, `lib`, `runtime`), the commands in
  `/usr/bin`, a menu entry for each window application. fsh's own packages install `/opt/fsh`, `/usr/bin/fsh` (in `/etc/shells`) and `/usr/bin/fshdb`, and no menu entry.
- **macOS**: the window applications as a `.dmg` (an application to drag to Applications); the terminal programs as a
  `.pkg`: `pfv` (`/usr/local/lib/parley/parley-files-viewer-tui`, `/usr/local/bin/pfv`), `pssh`
  (`/usr/local/lib/parley/parley-ssh`, `/usr/local/bin/pssh`), and fsh's own, `fsh` and `fshdb`
  (`/usr/local/lib/parley/fsh`, `/usr/local/bin/fsh` in `/etc/shells`, `/usr/local/bin/fshdb`).
- **Windows** (`.msi`): `C:\Program Files\NAME`, with Start menu entries (group Parley). The
  installers don't change `PATH`, except fsh's own: `fsh.exe` and `fshdb.exe` have no Start menu
  entry, and their folder is added to the system's `PATH`.

fsh and fshdb are commands, not desktop applications, on every platform. The desktop
applications are Fsh Studio, parley-files-viewer and Parley SQL, each with its own installer and its
own Java runtime. Parley SQL's runtime has all of Java SE, for the JDBC drivers you add.

The servers are not packaged here: `parley-server-admin` is how they are installed and run
(below).

## parley-server-admin and the servers

`packaging/server-admin.sh` builds everything from the repositories beside this one into one
archive: the server manager, a plugin folder for each server or suite (`mail`, `dns`, `ftp`,
`mqtt`), the web application, checksums and `install.sh`. On the server (Linux, with Java,
Tomcat 10.1 and a `parley` account):

```sh
tar xzf parley-server-admin-*.tar.gz && cd parley-server-admin-*/
sudo ./install.sh install        # keeps what it replaces; "rollback" puts it back
sudo nano /etc/parley/parley-manager.properties     # the first time: data store and user registry
sudo ./install.sh switch         # stops the old services and web apps, starts parley-manager
sudo -u parley parley-manager add-administrator admin@example.com
```

`switch` also takes the old installation's webmail, web shell and Java options out of Tomcat, and
restarts it. `sudo ./install.sh old-services` goes back to the old installation. `install.sh --help` says what goes
where.

## Running the scripts

Build all of Parley first, from the repositories beside this one (`packaging/checkout.sh` clones
those that are missing):

```sh
mvn install -DskipTests                       # in parley-build
packaging/package.sh all                      # plain archives and installers for this platform
packaging/package.sh --types plain fshstudio   # one kind, one application
packaging/native.sh fsh fshstudio             # native binaries (GraalVM as JAVA_HOME)
```

`--version` and `--label` name the files (`--label preview.20261024` gives `2.0.0-preview.20261024`;
the Linux packages' versions sort before `2.0.0`'s). The applications are described in `apps/*.conf`.

Needs: a JDK 17 or later with `jlink` and `jpackage` (25 for fsh's AOT cache); `dpkg-deb` and
`rpmbuild` on Linux; the WiX Toolset on Windows (for jpackage), and the MSVC build tools for fsh's
keyboard library; GraalVM 24 or later for the native binaries.

An installer's Java runtime holds the Java modules its jars use (jdeps reads the `lib` folder), plus
what is found only at run time (elliptic curves, more encodings, every locale, zip file systems, DNS
through JNDI, `jdk.unsupported`, the JMX agent). The servers' is about 82 MB (all of Java SE was 96
MB): they use `java.desktop` (FTP's THMB thumbnails, the certificate dialog) and the rest is the JVM
itself. `PARLEY_RUNTIME_MODULES=java.se` (any comma-separated list) replaces what jdeps finds, for
plugins that need more than the jars in `lib`.

## The workflow

`preview.yml` runs by hand (Actions > preview > Run workflow), with other branches for some
repositories if you like (`parley-fsh=installers parley-ssh=my-branch`), and every night when one of the
`master` branches (or this repository) has changed since the last run that built. A
scheduled run uses the workflow on this repository's default branch.

With the secret `PARLEY_RELEASE_TOKEN` (a token that can write releases in parley-project's
repositories), each application's files also go on the pre-release `v2.0.0-preview` of its own
repository (`publish.txt`), where people without access to this one can download them.
