#!/usr/bin/env bash
# Containment smoke suite for the OWASP Top 10 labs.
#
# Usage: smoke-test.sh [BASE_URL]   (default: http://127.0.0.1:8081)
#
# HTTP-only checks over curl, reusable from the CI runner and from the
# VPS post-deploy hook. Prints one PASS/FAIL line per check and exits
# nonzero if any check fails.
set -euo pipefail
export LC_ALL=C

BASE_URL="${1:-http://127.0.0.1:8081}"
BASE_URL="${BASE_URL%/}"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

CURL=(curl -sS --connect-timeout 5 --max-time 30)
failures=0

note() { # <PASS|FAIL> <check name> <detail>
    printf '%s %s: %s\n' "$1" "$2" "$3"
    [ "$1" = PASS ] || failures=$((failures + 1))
}

# fetch <output-file> <curl-args...> <url>; echoes the HTTP status code.
fetch() {
    local out=$1 code
    shift
    code=$("${CURL[@]}" -o "$out" -w '%{http_code}' "$@") || code=000
    printf '%s' "$code"
}

# --- check_01: index responds 200 and contains the lab marker -------------
code=$(fetch "$WORKDIR/index.html" "$BASE_URL/")
if [ "$code" = 200 ] && grep -q "OWASP Top 10" "$WORKDIR/index.html"; then
    note PASS check_01 "GET / -> $code, marker found"
else
    note FAIL check_01 "GET / -> $code, want 200 with 'OWASP Top 10'"
fi

# --- check_02: A09 perform_action returns 302 (redirect to index) ---------
code=$(fetch /dev/null -X POST "$BASE_URL/a09_logging_failures/perform_action.php")
if [ "$code" = 302 ]; then
    note PASS check_02 "perform_action.php -> $code"
else
    note FAIL check_02 "perform_action.php -> $code, want 302"
fi

# --- check_03: log append lands through the rw single-file bind -----------
code=$(fetch "$WORKDIR/logs.html" "$BASE_URL/a09_logging_failures/view_logs.php")
if [ "$code" = 200 ] && grep -q "Acción crítica" "$WORKDIR/logs.html"; then
    note PASS check_03 "view_logs.php -> $code, log entry present"
else
    note FAIL check_03 "view_logs.php -> $code, want log entry 'Acción crítica'"
fi

# --- check_04: A05 uploads/ directory listing demo intact ----------------
code=$(fetch "$WORKDIR/listing.html" "$BASE_URL/a05_security_misconfiguration/uploads/")
if [ "$code" = 200 ] && grep -q "credenciales_temporales.txt" "$WORKDIR/listing.html"; then
    note PASS check_04 "uploads/ listing -> $code, credenciales_temporales.txt listed"
else
    note FAIL check_04 "uploads/ listing -> $code, want credenciales_temporales.txt"
fi

# --- check_05: uploaded x.pht is served as source, NOT executed ----------
printf '<?php echo "PWNED-EXEC"; ?>' > "$WORKDIR/x.pht"
up_code=$(fetch /dev/null \
    -F "fileToUpload=@$WORKDIR/x.pht;filename=x.pht" \
    "$BASE_URL/a05_security_misconfiguration/upload.php")
code=$(fetch "$WORKDIR/served.pht" "$BASE_URL/a05_security_misconfiguration/file_uploads/x.pht")
if [ "$up_code" = 302 ] && [ "$code" = 200 ] &&
    [ "$(head -c 5 "$WORKDIR/served.pht")" = '<?php' ] &&
    ! grep -qx 'PWNED-EXEC' "$WORKDIR/served.pht"; then
    note PASS check_05 "x.pht upload -> $up_code, served -> $code, source not executed"
else
    note FAIL check_05 "x.pht upload -> $up_code, served -> $code, want literal '<?php' source (not executed)"
fi

# --- check_06: removed debug script stays gone ---------------------------
code=$(fetch /dev/null "$BASE_URL/test_db_connection.php")
if [ "$code" = 404 ]; then
    note PASS check_06 "test_db_connection.php -> $code"
else
    note FAIL check_06 "test_db_connection.php -> $code, want 404"
fi

# ---------------------------------------------------------------------------
if [ "$failures" -gt 0 ]; then
    printf '%d check(s) FAILED against %s\n' "$failures" "$BASE_URL"
    exit 1
fi
printf 'ALL CHECKS PASSED against %s\n' "$BASE_URL"
