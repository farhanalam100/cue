#!/bin/sh
# End-to-end test against a real server in a temporary folder.
set -u
S="$PWD/server.exe"; T=$(mktemp -d); cd "$T" || exit 1
W=$("$S" add-token alice work); P=$("$S" add-token alice personal)
"$S" serve 8765 >/dev/null & PID=$!
trap 'kill $PID; rm -rf "$T"' EXIT
sleep 1
fail=0
call() { curl -s -w ' %{http_code}' -X POST "http://127.0.0.1:8765$2" \
  -H "Authorization: Bearer $1" -H "Idempotency-Key: $3" --data-binary "$4"; }
expect() { case "$2" in *"$3"*) echo "ok   $1";; *) echo "FAIL $1: $2"; fail=1;; esac; }
expect "personal save"      "$(call $P /save a 'doctor visit monday')" 'p-1'
expect "work save"          "$(call $W /save a 'login uses OAuth')" 'w-1'
expect "work sees nothing personal" "$(call $W /recall r doctor)" '"items":[]'
expect "work cannot share it" "$(call $W /share/p-1 b '')" '404'
expect "secret blocked"     "$(call $W /save c 'sk-abcdefgh12345678')" '422'
expect "bad token"          "$(call nope /recall r doctor)" '401'
expect "personal shares"    "$(call $P /share/p-1 s '')" 's-1'
expect "work sees shared"   "$(call $W /recall r doctor)" 'doctor visit'
expect "forget"             "$(call $P /forget/s-1 f '')" '200'
expect "gone from disk"     "$(grep -c doctor data/alice.log)" '0'
exit $fail
