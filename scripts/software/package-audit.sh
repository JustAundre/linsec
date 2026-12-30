#!/usr/bin/env bash





#
# Environment Setup
#
# Note: not package names—theyre binaries.
badware=(
	telnet in.telnetd rsh rwho rusers ftp tftp in.tftpd finger
	talk in.talkd inetd xinetd rpcbind ypserv ypbind exportfs
	snmpd pptpd sendmail cups-browsed bluetoothd nscd x11vnc
	xrdp transmission-gtk xprobe2 vncserver showmount in.fingerd
	vsftpd proftpd pure-ftpd
)
crackers=(
	nmap ncat nc socat cryptcat masscan zmap hping3 netdiscover
	arp-scan john hashcat hydra medusa ncrack ophcrack fcrackzip
	pdfcrack doona crunch cewl Crack wireshark tshark tcpdump
	ettercap dsniff sslstrip yersinia macchanger aircrack-ng
	reaver wifite nikto sqlmap sshpass wpscan dirb gobuster
	burpsuite zaproxy msfconsole proxychains4 tor kismet wfuzz
)
services=(
	apache2 httpd nginx lighttpd catalina.sh jetty.sh php-fpm
	mysqld mariadbd postgres redis-server memcached mongod
	squid named slapd smbd nmbd dovecot rabbitmq-server node
)





#
# Identify Common Unauthorized Software
#
log i 'Querying for common unauthorized software (this will take a while)...'
packages_for_commands() {
	local binary path owner
	for binary in "$@"; do
		path="$(type -P -- "${binary}")" || continue
		path="$(realpath -e -- "${path}")" || continue
		if IFS= read -r -d '' owner < <(ufpm query-owner "${path}") && [[ -n ${owner} ]]; then
			printf '%s\n' "${owner}"
		else
			log w "Could not identify the package owning ${path@Q}" >&2
		fi
	done
}
mapfile -t identified_pkgs < <(packages_for_commands "${badware[@]}" "${crackers[@]}" | sort -u)





#
# Identify Binaries with No Associated Package
#
log i 'Querying for binaries with no associated package (this will take a while)...'
IFS=':' read -r -a PATH_array <<<"${PATH}"
# A failed lookup is not evidence that a file is safe to delete.
while IFS='' read -r -d '' bin; do
	ufpm query-owner "${bin}" >/dev/null || printf '%q\n' "${bin}"
done < <(
	find "${PATH_array[@]}" -type f -executable -exec realpath -z {} + |
		sort -uz
) >"${log_dir}/unknown-package-owners.txt"
if [[ -s ${log_dir}/unknown-package-owners.txt ]]; then
	log w "Review binaries with unknown package owners in ${log_dir}/unknown-package-owners.txt"
fi





#
# Identify Services
#
log i 'Querying for common services (this will take a while)...'
mapfile -t identified_services < <(packages_for_commands "${services[@]}" | sort -u)





#
# Query User for Removal
#
selections=()
if ((${#identified_pkgs[@]})); then
	mapfile -t -d '' selections < <(PS2='Select identified potentially unwanted software to remove' cl-new -m -o -- "${identified_pkgs[@]}")
fi
if ((${#identified_services[@]})); then
	mapfile -t -d '' -O "${#selections[@]}" selections < <(PS2='Select services to remove' cl-new -m -o -- "${identified_services[@]}")
fi
for selection in "${selections[@]}"; do
	case "${pkg_backend}" in
	'apt-get')
		"${pkg_backend}" remove --purge -y "${selection}"
		;;
	'dnf'|'yum')
		"${pkg_backend}" remove -y "${selection}"
		;;
	'pacman')
		"${pkg_backend}" -Rns --noconfirm "${selection}"
		;;
	'pkg')
		"${pkg_backend}" delete -y "${selection}"
		;;
	esac
done
