#!/bin/sh
# Runs the tests of every module, or only of the ones named: ./test.sh editor git
set -e
cd "$(dirname "$0")"
. tools/env.sh

for dir in src/text/* src/code/* src/system/* src/extras/*; do
	name=${dir##*/}
	if [ $# -gt 0 ]; then
		case " $* " in *" $name "*) ;; *) continue ;; esac
	elif ! grep -qs '^@test' "$dir"/*.ha; then
		continue
	fi
	echo "== $name"
	# libc for the pty and pipes
	case $name in
		term | lsp | builder) hare test -lc "./$dir" ;;
		*) hare test "./$dir" ;;
	esac
done
