#!/usr/bin/env bash
# Build the archive that installs parley-server-admin on a server: one file holding the server
# manager, a plugin folder for each server or suite, the web application, the install script and
# checksums. All of it comes from one build of the repositories beside this one.
#
#   dist/parley-server-admin-DATE-COMMIT.tar.gz   (and .sha256)
#
# In it:
#   manager/lib/       the manager's class path: parley-server-admin's classes and the jars of
#                      its war (the framework, the database data store and user registry, MySQL)
#   plugins/NAME/      a server or suite: its jars, and in lib/ what they need that the manager
#                      doesn't have
#   web/               parley-server-admin.war
#   install.sh, files/ what installs it (see server-admin/install.sh)
#   BUILD.txt          the commit of every repository
#
# Usage: packaging/server-admin.sh [--out DIR] [--skip-build]
#   --out DIR      where the archive goes (default: dist in parley-build)
#   --skip-build   package what an earlier run of this script built
# Needs a JDK 17 or later and Maven (MVN names another mvn).

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
build=$(cd "$here/.." && pwd)
root=$(cd "$build/.." && pwd)
mvn=${MVN:-mvn}
# the aggregator that builds Parley (another one builds with only some of the repositories there)
aggregator=${PARLEY_AGGREGATOR:-$build/pom.xml}

# the plugin folders, and the modules whose servers each one holds
plugins="mail dns ftp mqtt"
modules_of() {
	case $1 in
	mail) echo "parley-smtp parley-imap parley-pop3" ;;
	dns) echo "parley-dns" ;;
	ftp) echo "parley-ftp" ;;
	mqtt) echo "parley-mqtt" ;;
	esac
}

out="$build/dist"
skip=no
while [ $# -gt 0 ]; do
	case $1 in
	--out) out=$2; shift ;;
	--skip-build) skip=yes ;;
	-h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "server-admin.sh: unknown option $1" >&2; exit 2 ;;
	esac
	shift
done

sha256() {
	if command -v sha256sum > /dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi
}

# ---------------------------------------------------------------- build

if [ "$skip" = no ]; then
	projects=":parley-server-admin"
	for p in $plugins; do
		for m in $(modules_of "$p"); do projects="$projects,:$m"; done
	done
	"$mvn" -B -q -f "$aggregator" -Pmysql-store -pl "$projects" -am clean install -DskipTests
fi

admin=$root/parley-server-admin
war=$admin/target/admin.war
classes=$admin/target/admin-classes.jar
for f in "$war" "$classes"; do
	[ -f "$f" ] || { echo "server-admin.sh: $f is missing: run without --skip-build" >&2; exit 1; }
done

# ---------------------------------------------------------------- collect

commit=$(git -C "$admin" rev-parse --short HEAD)
name=parley-server-admin-$(date +%Y%m%d-%H%M)-$commit
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
top=$work/$name
mkdir -p "$top/manager/lib" "$top/plugins" "$top/web" "$top/files"

cp "$war" "$top/web/parley-server-admin.war"
(cd "$work" && mkdir war && cd war && jar xf "$war" WEB-INF/lib)
cp "$work"/war/WEB-INF/lib/*.jar "$top/manager/lib/"
cp "$classes" "$top/manager/lib/parley-server-admin-classes.jar"
ls "$top/manager/lib" | grep -q '^mysql-connector' || {
	echo "server-admin.sh: the war has no database driver: it was built without -Pmysql-store" >&2
	exit 1
}

for p in $plugins; do
	mkdir -p "$top/plugins/$p/lib"
	for m in $(modules_of "$p"); do
		version=$("$mvn" -B -q -f "$root/$m/pom.xml" help:evaluate -Dexpression=project.version -DforceStdout)
		cp "$root/$m/target/$m-$version.jar" "$top/plugins/$p/"
		"$mvn" -B -q -f "$root/$m/pom.xml" dependency:copy-dependencies -DincludeScope=runtime \
			-Dmdep.useBaseVersion=true -DoutputDirectory="$work/deps/$p"
	done
	for jar in "$work/deps/$p"/*.jar; do
		[ -f "$jar" ] || continue
		file=$(basename "$jar")
		# what the manager has, and what is already one of this folder's own jars, isn't repeated
		[ -e "$top/manager/lib/$file" ] || [ -e "$top/plugins/$p/$file" ] || cp "$jar" "$top/plugins/$p/lib/"
	done
done
# a jar that is one folder's own (parley-dns) isn't repeated in another's lib: the folders share one
# class loader, and all of them are installed together
for jar in "$top"/plugins/*/lib/*.jar; do
	[ -f "$jar" ] || continue
	for own in "$top"/plugins/*/"$(basename "$jar")"; do
		if [ -f "$own" ]; then rm "$jar"; break; fi
	done
done
rmdir "$top"/plugins/*/lib 2> /dev/null || true

cp "$here/server-admin/install.sh" "$top/"
chmod 755 "$top/install.sh"
cp "$here/server-admin/parley-manager.service" "$here/server-admin/parley-manager.properties" \
	"$here/server-admin/parley-server-admin.xml" "$top/files/"

{
	echo "Built $(date '+%Y-%m-%d %H:%M %Z')"
	for d in "$root"/parley-* "$root"/swing-widgets; do
		[ -e "$d/.git" ] || continue
		changed=""
		[ -z "$(git -C "$d" status --porcelain --untracked-files=no)" ] || changed=" with uncommitted changes"
		echo "$(basename "$d") $(git -C "$d" rev-parse --short HEAD) $(git -C "$d" rev-parse --abbrev-ref HEAD)$changed"
	done
} > "$top/BUILD.txt"

(cd "$top" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | while read -r f; do sha256 "$f"; done > SHA256SUMS)

mkdir -p "$out"
COPYFILE_DISABLE=1 tar -C "$work" -czf "$out/$name.tar.gz" "$name"
(cd "$out" && sha256 "$name.tar.gz" > "$name.tar.gz.sha256")
echo "$out/$name.tar.gz"
