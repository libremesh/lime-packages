#!/bin/sh
# from https://github.com/freifunk-gluon/gluon/blob/main/scripts/lint-sh.sh

set -e

LL="${LOG_LEVEL:-"1"}"

is_scriptfile() {
	echo "$1" | grep -q '\.sh$' || head -n1 "$1" | grep -qE '^#!(.*\<bash|/bin/sh)$'
}

is_initscript() {
	head -n1 "$1" | grep -qxF '#!/bin/sh /etc/rc.common'
}

check_scriptfile() {
	find "$1" -type f | while read -r file; do
		is_scriptfile "$file" || continue

		[ "$LL" != "0" ] && echo "Checking $file"
		shellcheck -f gcc "$file"
	done
}

local="$1"
if [ "$local" != "" ]; then
	if [ -d "./${local}" ]; then
		find "./${local}" -type f | while read -r file; do
			is_scriptfile "$file" || continue

			[ "$LL" != "0" ] && echo "Checking $file"
			shellcheck -f gcc "$file"
		done
	elif [ -f "./${local}" ]; then
		[ "$LL" != "0" ] && echo "Checking $local"
		shellcheck -f gcc "$local"
	fi
	return
fi

check_scriptfile "scripts"
check_scriptfile "tests"
check_scriptfile "tools"

find packages -type f | while read -r file; do
	if is_scriptfile "$file"; then
		[ "$LL" != "0" ] && echo "Checking $file"
		shellcheck -f gcc -x -s sh -e SC2039,SC3043,SC3037,SC3057 "$file"
	elif is_initscript "$file"; then
		[ "$LL" != "0" ] && echo "Checking $file (initscript)"
		shellcheck -f gcc -x -s sh -e SC2034,SC2039,SC3043,SC3037,SC3057 "$file"
	fi
done

shellcheck -f gcc -x run_tests
