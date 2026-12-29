#!/usr/bin/env bash
# Install parley-server-admin on a Linux server, from the unpacked archive this script is in.
# Run it with sudo.
#
#   sudo ./install.sh install        put this build in place, keeping what was there
#   sudo ./install.sh rollback       put back what the last install replaced
#   sudo ./install.sh switch         stop the old Parley services and web applications, start the manager
#   sudo ./install.sh old-services   stop the server manager and put the old installation back
#        ./install.sh status         what is running
#
# What "install" puts where:
#   /usr/local/lib/parley/manager/lib                  the manager's jars
#   /usr/local/lib/parley/manager/plugins/NAME         a server or suite (other folders are left)
#   /usr/share/parley-server-admin/                    the web application
#   /etc/tomcat10/Catalina/localhost/                  its context file, only when there is none
#   /etc/systemd/system/parley-manager.service         the service
#   /usr/local/bin/parley-manager                      the manager's command (add-administrator)
#   /etc/parley/parley-manager.properties              the settings, only when there are none
# What it replaces is kept in /var/backups/parley-server-admin/TIME. Settings are never replaced.
# A running manager is restarted, which restarts its servers.
#
# Besides the old services, "switch" takes out of Tomcat the old mail admin, webmail and web shell, and
# takes the old installation's -Dparley.iam.* and -Dparley.mail.* options out of /etc/default/tomcat10:
# Tomcat's web applications share one Java process, so those would override the new settings file. It
# restarts Tomcat. "old-services" puts all of it back.
#
# Options:
#   --java PATH   the Java the manager runs with (default: java on PATH)
#   --root DIR    do it all below DIR, without accounts or services (to see what it would make)
#   --yes         don't ask before "switch"

set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
command=""
root=""
java=""
yes=no
while [ $# -gt 0 ]; do
	case $1 in
	install|rollback|switch|old-services|status) command=$1 ;;
	--java) java=$2; shift ;;
	--root) root=$2; shift ;;
	--yes) yes=yes ;;
	-h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "install.sh: unknown argument $1 (--help)" >&2; exit 2 ;;
	esac
	shift
done
[ -n "$command" ] || { sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

user=parley
lib=/usr/local/lib/parley/manager/lib
plugins=/usr/local/lib/parley/manager/plugins
war=/usr/share/parley-server-admin/parley-server-admin.war
context=/etc/tomcat10/Catalina/localhost/admin.xml
# the context file of the longer name, /parley-server-admin, which this replaces
long_context=/etc/tomcat10/Catalina/localhost/parley-server-admin.xml
unit=/etc/systemd/system/parley-manager.service
cmd=/usr/local/bin/parley-manager
conf=/etc/parley
backups=/var/backups/parley-server-admin
# what "switch" turns off: the services and timer of the old installation, and parley-mail-admin
old_units="parley-mail.service parley-dns.service parley-mqtt.service parley-health.timer"
old_context=/etc/tomcat10/Catalina/localhost/parley-mail-admin.xml
# the old webmail and web shell (a context file that names PARLEY_CONF is a new one and is left)
old_apps="/etc/tomcat10/Catalina/localhost/mail.xml /etc/tomcat10/Catalina/localhost/fsh.xml"
tomcat_default=/etc/default/tomcat10
webapps=/var/lib/tomcat10/webapps
# one Java option of the old installation: -Dparley.iam.NAME=value or -Dparley.mail.NAME=value
old_option="-Dparley\.(iam|mail)\.[A-Za-z0-9._-]+=('[^']*'|\$\([^)]*\)|[^ \"']*)"

die() { echo "install.sh: $*" >&2; exit 1; }

# systemctl, unless this is a trial run under --root
service() {
	if [ -n "$root" ]; then
		echo "  (--root: not run: systemctl $*)"
	else
		systemctl "$@"
	fi
}

running() { [ -z "$root" ] && systemctl is-active --quiet "$1"; }

need_root() {
	[ -n "$root" ] || [ "$(id -u)" = 0 ] || die "run it with sudo"
}

# ---------------------------------------------------------------- install

verify() {
	(cd "$here" && sha256sum --quiet -c SHA256SUMS) || die "the files don't match their checksums; unpack the archive again"
}

find_java() {
	[ -n "$java" ] || java=$(command -v java || true)
	[ -n "$java" ] || die "no Java: install one (apt install default-jdk-headless) or give --java"
	java=$(readlink -f "$java")
	"$java" -version > /dev/null 2>&1 || die "$java doesn't run"
}

# keep PATH as it is now; one that isn't there is noted, so that rollback removes what is made
keep() {
	echo "$1" >> "$backup/paths"
	if [ -e "$root$1" ]; then
		mkdir -p "$backup/files$(dirname "$1")"
		cp -a "$root$1" "$backup/files$1"
	fi
}

install_all() {
	need_root
	verify
	find_java
	if [ -z "$root" ]; then
		id "$user" > /dev/null 2>&1 || die "there is no account $user: useradd --system --home-dir /var/lib/parley $user"
	fi

	backup=$root$backups/$(date +%Y%m%d-%H%M%S)
	[ ! -e "$backup" ] || die "$backup is there already; wait a second"
	mkdir -p "$backup"
	chmod 700 "$backup"
	: > "$backup/paths"
	keep "$lib"
	for p in "$here"/plugins/*/; do keep "$plugins/$(basename "$p")"; done
	keep "$war"
	keep "$context"
	keep "$long_context"
	keep "$unit"
	keep "$cmd"
	[ ! -f "$here/BUILD.txt" ] || cp "$here/BUILD.txt" "$backup/replaced-by.txt"

	mkdir -p "$root$(dirname "$lib")" "$root$plugins" "$root$(dirname "$war")" "$root$(dirname "$context")" \
		"$root$(dirname "$unit")" "$root$(dirname "$cmd")" "$root$conf" "$root/var/lib/parley"
	# (a whole folder is replaced: two versions of a jar are never on a class path)
	rm -rf "$root${lib:?}"
	cp -R "$here/manager/lib" "$root$lib"
	for p in "$here"/plugins/*/; do
		n=$(basename "$p")
		rm -rf "$root${plugins:?}/${n:?}"
		cp -R "$here/plugins/$n" "$root$plugins/$n"
	done
	chmod -R a+rX,go-w "$root$(dirname "$lib")"
	install -m 644 "$here/web/parley-server-admin.war" "$root$war"

	sed "s#@JAVA@#$java#g" "$here/files/parley-manager.service" > "$root$unit"
	cat > "$root$cmd" <<-END
	#!/bin/sh
	# the server manager's command, with the manager's jars and settings
	export PARLEY_CONF="\${PARLEY_CONF:-$conf/parley.properties}"
	exec "$java" -cp "$lib/*" us.bringardner.parley.server.admin.logs.AdminManagerMain "\$@"
	END
	chmod 755 "$root$cmd"

	[ -e "$root$conf/parley.properties" ] || touch "$root$conf/parley.properties"
	if [ ! -e "$root$conf/parley-manager.properties" ]; then
		install -m 640 "$here/files/parley-manager.properties" "$root$conf/parley-manager.properties"
		[ -n "$root" ] || chown "root:$user" "$root$conf/parley-manager.properties"
		echo "  made $conf/parley-manager.properties: fill it in"
	fi
	# (moved, so what a deployer set in it stays; two context files would run the application twice)
	if [ -e "$root$long_context" ]; then
		if [ -e "$root$context" ]; then
			rm -f "$root$long_context"
		else
			mv "$root$long_context" "$root$context"
		fi
		echo "  the web application is now at /admin, no longer /parley-server-admin"
	fi
	if [ ! -e "$root$context" ]; then
		install -m 644 "$here/files/parley-server-admin.xml" "$root$context"
		echo "  made $context"
	else
		# Tomcat deploys the new war when the context file changes
		touch "$root$context"
	fi
	if [ -z "$root" ]; then
		chown "$user:$(id -gn $user)" /var/lib/parley
		if id tomcat > /dev/null 2>&1 && ! id -nG tomcat | grep -qw "$user"; then
			echo "  the web application can't read the settings yet: usermod -aG $user tomcat; systemctl restart tomcat10"
		fi
	fi
	service daemon-reload
	if running parley-manager; then
		echo "  restarting parley-manager"
		service restart parley-manager
	fi
	echo "installed; what was there is in ${backup#$root}"
}

# ---------------------------------------------------------------- rollback

rollback_all() {
	need_root
	backup=$(ls -d "$root$backups"/2*[0-9] 2> /dev/null | tail -n 1 || true)
	[ -n "$backup" ] || die "there is nothing to put back"
	local was=no
	if running parley-manager; then was=yes; service stop parley-manager; fi
	while read -r path; do
		rm -rf "$root${path:?}"
		if [ -e "$backup/files$path" ]; then
			mkdir -p "$root$(dirname "$path")"
			cp -a "$backup/files$path" "$root$path"
		fi
	done < "$backup/paths"
	[ ! -e "$root$context" ] || touch "$root$context"
	mv "$backup" "$backup.used"
	service daemon-reload
	if [ $was = yes ] && [ -e "$root$unit" ]; then service start parley-manager; fi
	echo "put back what ${backup#$root} held"
}

# ---------------------------------------------------------------- switching

setting() { # KEY: its value in the manager's settings, or nothing
	sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$root$conf/parley-manager.properties" | tail -n 1
}

# true when Tomcat's defaults still give the old installation's options
has_old_options() {
	[ -f "$root$tomcat_default" ] && grep -v '^[[:space:]]*#' "$root$tomcat_default" | grep -Eq -- '-Dparley\.(iam|mail)\.'
}

# take the old installation's web applications and Java options out of Tomcat
leave_tomcat() {
	local changed=no
	if has_old_options; then
		local edited
		edited=$(mktemp)
		sed -E "/^[[:space:]]*#/!s/[[:space:]]*$old_option//g" "$root$tomcat_default" > "$edited"
		if ! bash -n "$edited" || grep -v '^[[:space:]]*#' "$edited" | grep -Eq -- '-Dparley\.(iam|mail)\.'; then
			rm -f "$edited"
			die "can't take the old options out of $tomcat_default: remove -Dparley.iam.* and -Dparley.mail.* from it and run this again"
		fi
		[ -e "$root$backups/tomcat10.default" ] || cp -p "$root$tomcat_default" "$root$backups/tomcat10.default"
		# (written into the file, so its owner and mode stay)
		cat "$edited" > "$root$tomcat_default"
		rm -f "$edited"
		changed=yes
		echo "  took the old options out of $tomcat_default"
	fi
	if [ -e "$root$old_context" ]; then
		mv "$root$old_context" "$root$backups/parley-mail-admin.xml"
		changed=yes
		echo "  took parley-mail-admin out of Tomcat (its files are kept)"
	fi
	for app in $old_apps; do
		if [ -e "$root$app" ] && ! grep -q PARLEY_CONF "$root$app"; then
			mkdir -p "$root$backups/old-apps"
			mv "$root$app" "$root$backups/old-apps/"
			changed=yes
			echo "  took $(basename "$app" .xml) out of Tomcat (its files are kept)"
		fi
	done
	# (Tomcat leaves an application's unpacked folder behind, and would go on trying to start it)
	for app in $old_apps; do
		local name
		name=$(basename "$app" .xml)
		if [ -d "$root$webapps/$name" ] && [ ! -e "$root$webapps/$name.war" ] && [ ! -e "$root$app" ]; then
			mkdir -p "$root$backups/old-apps/webapps"
			rm -rf "$root$backups/old-apps/webapps/${name:?}"
			mv "$root$webapps/$name" "$root$backups/old-apps/webapps/$name"
			changed=yes
			echo "  moved the unpacked $name out of $webapps"
		fi
	done
	if [ $changed = yes ] && running tomcat10; then
		echo "  restarting tomcat10"
		service restart tomcat10
	fi
}

# the settings and the web application are read by different accounts: say which password files the page can't use
check_password_files() {
	[ -z "$root" ] && id tomcat > /dev/null 2>&1 || return 0
	local file path
	{ grep -v '^[[:space:]]*#' "$conf/parley-manager.properties" | grep -o '@file:[^&[:space:]]*' || true; } | sort -u | while read -r file; do
		path=${file#@file:}
		case $path in
		"~/"*) path=$(getent passwd tomcat | cut -d: -f6)/${path#??} ;;
		esac
		if ! runuser -u tomcat -- test -r "$path"; then
			echo "  WARNING: the web application (account tomcat) can't read $path, named in $conf/parley-manager.properties"
		elif [ -n "$(find -L "$path" -maxdepth 0 -perm /077)" ]; then
			echo "  WARNING: Parley refuses $path: only its owner may have access to it"
		fi
	done
}

# put them back
rejoin_tomcat() {
	local changed=no
	if [ -e "$root$backups/tomcat10.default" ]; then
		cat "$root$backups/tomcat10.default" > "$root$tomcat_default"
		rm -f "$root$backups/tomcat10.default"
		changed=yes
		echo "  put the old options back in $tomcat_default"
	fi
	if [ -e "$root$backups/parley-mail-admin.xml" ]; then
		mv "$root$backups/parley-mail-admin.xml" "$root$old_context"
		changed=yes
		echo "  put parley-mail-admin back in Tomcat"
	fi
	for app in $old_apps; do
		local name
		name=$(basename "$app" .xml)
		if [ -d "$root$backups/old-apps/webapps/$name" ] && [ ! -e "$root$webapps/$name" ]; then
			mv "$root$backups/old-apps/webapps/$name" "$root$webapps/$name"
		fi
		local kept
		kept=$root$backups/old-apps/$(basename "$app")
		if [ -e "$kept" ]; then
			mv "$kept" "$root$app"
			changed=yes
			echo "  put $(basename "$app" .xml) back in Tomcat"
		fi
	done
	if [ $changed = yes ] && running tomcat10; then
		echo "  restarting tomcat10"
		service restart tomcat10
	fi
}

switch_to_manager() {
	need_root
	[ -e "$root$unit" ] || die "run install first"
	for key in 'parley\.manager\.dataStore' 'parley\.iam\.registry'; do
		[ -n "$(setting "$key")" ] || die "${key//\\/} is empty in $conf/parley-manager.properties"
	done
	if [ "$yes" != yes ]; then
		echo "This stops mail, DNS, FTP and MQTT on this server: $old_units."
		echo "It takes the old mail admin, webmail and web shell out of Tomcat and restarts Tomcat."
		echo "Check first that no domain still relies on this server as a name server."
		printf 'Type yes to go on: '
		read -r answer
		[ "$answer" = yes ] || die "nothing was changed"
	fi
	mkdir -p "$root$backups"
	local state=$root$backups/old-services
	# (kept from the first switch: a second one finds them off already)
	if [ ! -e "$state" ]; then
		: > "$state"
		for u in $old_units; do
			if [ -z "$root" ] && systemctl is-enabled --quiet "$u" 2> /dev/null; then echo "$u" >> "$state"; fi
		done
	fi
	for u in $old_units; do
		if [ -n "$root" ] || systemctl cat "$u" > /dev/null 2>&1; then
			service disable --now "$u"
		fi
	done
	leave_tomcat
	service enable --now parley-manager
	check_password_files
	echo "the server manager runs. If there is no administrator yet:"
	echo "  sudo -u $user parley-manager add-administrator NAME@DOMAIN"
}

switch_back() {
	need_root
	service disable --now parley-manager
	local state=$root$backups/old-services
	if [ -s "$state" ]; then
		while read -r u; do service enable --now "$u"; done < "$state"
	fi
	rm -f "$state"
	rejoin_tomcat
}

status() {
	for u in parley-manager.service tomcat10.service $old_units; do
		echo "$u: $(systemctl is-active "$u" 2> /dev/null || true), $(systemctl is-enabled "$u" 2> /dev/null || true)"
	done
	[ ! -f "$here/BUILD.txt" ] || head -n 1 "$here/BUILD.txt"
}

case $command in
install) install_all ;;
rollback) rollback_all ;;
switch) switch_to_manager ;;
old-services) switch_back ;;
status) status ;;
esac
