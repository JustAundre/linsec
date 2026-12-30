#!/usr/bin/env bash
# Fixtures define command stubs invoked by the sourced scripts.
# shellcheck disable=SC1091,SC2329
# Run with bash tests/linux-regression.sh. No root or installed PAM tools required.
set -eo pipefail
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
log() { :; }

# Limit sourced scripts to fixture executables and the stubs below.
mkdir -p "$tmp/bin" "$tmp/last dir" "$tmp/etc/pam.d" "$tmp/usr/share/pam-configs"
for cmd in find realpath sort grep sed cp; do
	ln -s "$(type -P "$cmd")" "$tmp/bin/$cmd"
done
for cmd in aircrack-ng hashcat nc xrdp squid mystery; do
	touch "$tmp/last dir/$cmd"
	chmod +x "$tmp/last dir/$cmd"
done

source bash-lib/ufpm.sh
pkg_backend=apt-get
dpkg() {
	case "$3" in
	/bin/nc|*/'last dir'/nc) echo 'netcat-openbsd: /bin/nc' ;;
	*/nc|*/mystery) echo 'no matching path' >&2; return 1 ;;
	*) echo "${3##*/}:amd64: $3" ;;
	esac
}
mapfile -t -d '' owners < <(ufpm query-owner /usr/bin/nc /usr/bin/hashcat)
[[ ${owners[*]} == 'netcat-openbsd hashcat' ]] || fail 'merged /usr or multi-arch lookup'
if ufpm query-owner /bin/hashcat /bin/mystery /bin/squid >"$tmp/owners"; then fail 'unknown owner succeeded'; fi
mapfile -t -d '' owners <"$tmp/owners"
[[ ${#owners[@]} == 3 && ${owners[0]} == hashcat && -z ${owners[1]} && ${owners[2]} == squid ]] || fail 'stale package name'
(
	rpm() { echo "file is not owned"; return 1; }
	if pkg_backend=dnf ufpm query-owner /bin/mystery >"$tmp/owners"; then fail 'RPM error succeeded'; fi
	mapfile -t -d '' owners <"$tmp/owners"
	[[ ${#owners[@]} == 1 && -z ${owners[0]} ]] || fail 'RPM diagnostic became a package'
)
(
	PATH="$tmp/bin:$tmp/last dir"
	log_dir="$tmp"
	cl-new() {
		shift 3
		printf '%s\n' "$@" >>"$tmp/menus"
		printf '%s\0' "$1"
	}
	apt-get() { echo "$*" >>"$tmp/actions"; }
	source scripts/software/package-audit.sh
	[[ $(<"$tmp/menus") == $'aircrack-ng\nhashcat\nnetcat-openbsd\nxrdp\nsquid' ]] || fail 'software/service menus'
	[[ $(<"$tmp/actions") == $'remove --purge -y aircrack-ng\nremove --purge -y squid' ]] || fail 'selected packages'
	[[ $(<"$tmp/unknown-package-owners.txt") == *mystery && $(<"$tmp/unknown-package-owners.txt") != *hashcat* ]] || fail 'unowned executable missing from report'
)
echo 'PASS package lookup, review and removal menus'

test_users() (
	PATH="$tmp/bin"
	passwd_arr=('root:x:0:0::/root:/bin/bash' 'regular:x:1001:1001::/home/r:/bin/bash'
		'low:x:400:400::/home/l:/bin/sh' 'hidden:x:401:401::/:/usr/sbin/nologin' 'disabled:x:402:402::/:/bin/false')
	groups_arr=('sudo:x:27:regular')
	SUDO_USER=regular
	filter="$1" target="$2" choice="$3"
	confirm() { [[ $1 == Exclude* && $filter == yes ]]; }
	id() { echo "$2"; }
	logname() { echo regular; }
	userdel() { echo "delete $*" >>"$tmp/account"; }
	passwd() { echo "passwd $*" >>"$tmp/account"; }
	cl-new() {
		if [[ $PS2 == 'Select users to modify' ]]; then
			shift 2
			printf '%s\n' "$@" >"$tmp/users"
			for row in "$@"; do
				if [[ $row == "$target "* ]]; then printf '%s\0' "$row"; fi
			done
		else
			printf '%s\0' "$choice"
		fi
	}
	: >"$tmp/account"
	source scripts/users.sh
	[[ $(<"$tmp/account") == "$4" ]] || fail "unexpected $choice result for $target"
)
test_users yes low 'Lock user' 'passwd -l low'
[[ $(<"$tmp/users") == *regular*low* && $(<"$tmp/users") != *hidden* && $(<"$tmp/users") != *disabled* ]] || fail 'login shell filter'
test_users no hidden 'Delete user' 'delete -r -f hidden'
[[ $(<"$tmp/users") == *regular*low*hidden*disabled* ]] || fail 'full account list'
test_users no root 'Delete user' ''
test_users no regular 'Delete user' ''
test_users no regular 'Lock user' ''
echo 'PASS account filters, ordinary actions and declined confirmations'

# Redirect absolute configuration paths in a temporary copy, never in the real script.
sed -e "s|/usr/share/pam-configs|$tmp/usr/share/pam-configs|g" -e "s|/etc/|$tmp/etc/|g" scripts/auth.sh >"$tmp/auth.sh"
test_history() (
	PATH="$tmp/bin"
	declare -A os_info=([ID]=linuxmint [ID_LIKE]='ubuntu debian')
	apt-get() { :; }
	reconfig() { :; }
	cl-new() {
		for item in "$@"; do
			if [[ $item == 'Enforce password history' ]]; then printf '%s\0' "$item"; fi
		done
	}
	install() { cp "${@: -2}"; }
	pam-auth-update() {
		[[ " $* " == *' linsec-pwhistory '* ]] || fail 'history profile not enabled'
		sed -n '/^Password-Initial:/{n;s/^/password /p;}' "$tmp/usr/share/pam-configs/linsec-pwhistory" >"$tmp/etc/pam.d/common-password"
	}
	source "$tmp/auth.sh" <<<"$1"
	[[ $(<"$tmp/etc/pam.d/common-password") == *"pam_pwhistory.so remember=$2" ]] || fail 'password history count'
)
test_history '' 14
test_history $'0\ninvalid\n401\n24' 24
echo 'PASS password history menu, default, validation and replacement'
