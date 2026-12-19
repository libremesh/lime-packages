#!/bin/sh

echo "Usage: ./scripts/remove_comments.sh (|sh|lua)"

mkdir -p .out~/scripts_sh .out~/scripts_lua

files_sh_list=$(printf "%s" "$(grep -rm1 '^' packages | grep ':#!/bin/sh' | cut -d':' -f1) $(ls packages/*/files/etc/uci-defaults/*)" | sort -u)
for f in $files_sh_list; do
	sed "$f" \
		-e '/^.[ \t]*#\([^!].*\|\)$/d' \
		-e '/^$/d' |
		grep -Pv '(?=^((?!SPDX|Copyright|Copyleft|^#!).)*$)^#' \
			>./.out~/scripts_sh/"$(basename "$f")"
done

files_lua_list=$(grep -rm1 '^' packages | grep ':#!/\(usr/bin/lua\|usr/bin/env lua\)' | cut -d':' -f1)
for f in $files_lua_list; do
	sed "$f" \
		-e '/^.[ \t]*--\([^!].*\|\)$/d' \
		-e '/^$/d' |
		grep -Pv '(?=^((?!SPDX|Copyright|Copyleft|^--!).)*$)^--' \
			>./.out~/scripts_lua/"$(basename "$f")"
done

# Check then the remaining comments with
#
[ "$1" = "sh" ] && grep "^[ \t]*#" .out~/scripts_sh/* | sed 's|.out~/scripts_sh/||g'
[ "$1" = "lua" ] && grep "^[ \t]*--" .out~/scripts_lua/* | sed 's|.out~/scripts_lua/||g'
