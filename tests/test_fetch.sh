#!/usr/bin/env bash
# Tests scripts/fetch-config.sh with stub curl and aws commands.
# On Windows: PYTHON=python bash tests/test_fetch.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/scripts/fetch-config.sh"
export PYTHON=${PYTHON:-python3}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
out="" url="" code_wanted=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift ;;
    -w) code_wanted=1; shift ;;
    -H|-X) shift ;;
    http*) url=$1 ;;
  esac
  shift
done
[ -e "$STUB/imds_down" ] && exit 7
emit() { if [ -n "$out" ]; then printf '%s' "$1" > "$out"; else printf '%s' "$1"; fi; }
status=200
case "$url" in
  */api/token) emit tok ;;
  */placement/region) emit us-east-1 ;;
  */tags/instance/*)
    f="$STUB/tags/${url##*/}"
    if [ -e "$f" ]; then emit "$(cat "$f")"; else status=404; emit "Not Found"; fi ;;
  *) status=404 ;;
esac
[ -n "$code_wanted" ] && printf '%s' "$status"
exit 0
STUB

cat > "$WORK/bin/aws" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB/calls"
[ -e "$STUB/aws_fails" ] && { echo "AccessDeniedException" >&2; exit 254; }
last=${!#}
case "$1 $2" in
  "appconfig get-hosted-configuration-version"|"appconfigdata get-latest-configuration")
    cat "$STUB/body" > "$last"
    echo '{"VersionLabel": "r-001", "ContentType": "application/json"}' ;;
  "appconfigdata start-configuration-session")
    echo '{"InitialConfigurationToken": "session-token"}' ;;
  *) exit 2 ;;
esac
STUB
chmod +x "$WORK/bin/curl" "$WORK/bin/aws"
export PATH="$WORK/bin:$PATH"

FAILS=0
fail() { echo "FAIL [$CASE] $*"; FAILS=$((FAILS + 1)); }

setup() { # case-name mode [version]
  CASE=$1
  export STUB="$WORK/$CASE/stub" APP_DIR="$WORK/$CASE/app"
  mkdir -p "$STUB/tags" "$APP_DIR"
  : > "$STUB/calls"
  printf true > "$STUB/tags/appconfig-enabled"
  printf app1 > "$STUB/tags/appconfig-app"
  printf env1 > "$STUB/tags/appconfig-env"
  printf prf1 > "$STUB/tags/appconfig-profile"
  printf '%s' "$2" > "$STUB/tags/appconfig-mode"
  [ -n "${3:-}" ] && printf '%s' "$3" > "$STUB/tags/appconfig-version"
  echo '{"greeting":"hello","logLevel":"info"}' > "$APP_DIR/base.json"
  cp "$APP_DIR/base.json" "$APP_DIR/config.json"
  echo '{"logLevel":"debug"}' > "$STUB/body"
}
run() { bash "$SCRIPT" "$@" > "$WORK/$CASE/log" 2>&1; RC=$?; }
expect_rc0() { [ "$RC" -eq 0 ] || { fail "exit $RC"; cat "$WORK/$CASE/log"; }; }
json() { # file python-expression-on-d
  "$PYTHON" -c 'import json,sys; d=json.load(open(sys.argv[1])); assert eval(sys.argv[2]), d' "$1" "$2" 2>/dev/null \
    || fail "$2 not true for $(cat "$1" 2>/dev/null)"
}
called() { grep -q -- "$1" "$STUB/calls" || fail "expected call: $1"; }
not_called() { grep -q -- "$1" "$STUB/calls" && fail "unexpected call: $1"; }
unchanged() {
  cmp -s "$APP_DIR/base.json" "$APP_DIR/config.json" || fail "config.json changed"
  [ "$(ls -A "$APP_DIR" | tr '\n' ' ')" = "base.json config.json " ] || fail "leftover files: $(ls -A "$APP_DIR")"
}
expect_failure() { [ "$RC" -ne 0 ] || fail "expected non-zero exit"; unchanged; }

setup enabled_missing pinned 1; rm "$STUB/tags/appconfig-enabled"; run; expect_rc0; unchanged; not_called appconfig
setup enabled_false pinned 1; printf false > "$STUB/tags/appconfig-enabled"; run; expect_rc0; unchanged; not_called appconfig

setup pinned_ok pinned 1; run; expect_rc0
json "$APP_DIR/config.json" 'd == {"greeting": "hello", "logLevel": "debug"}'
json "$APP_DIR/config.meta" 'd["mode"] == "pinned" and d["version"] == 1 and d["label"] == "r-001" and d["fetchedAt"]'
called '--version-number 1'
grep -q '^.*start ' "$WORK/$CASE/log" && grep -q 'done ' "$WORK/$CASE/log" || fail "no start/done timing lines"

setup latest_ok latest; run; expect_rc0
json "$APP_DIR/config.meta" 'd["mode"] == "latest" and d["version"] is None and d["label"] == "r-001"'
called '--configuration-token session-token'

setup arg_overrides_tag pinned 1; run 2; expect_rc0; called '--version-number 2'
setup empty_arg_uses_tag pinned 1; run ""; expect_rc0; called '--version-number 1'
setup latest_ignores_arg latest; run 2; expect_rc0; not_called '--version-number'
grep -qi 'ignor' "$WORK/$CASE/log" || fail "ignored argument not logged"

setup deep_merge pinned 1
echo '{"a":{"x":1,"y":2},"l":[1,2]}' > "$APP_DIR/base.json"
echo '{"a":{"y":3},"l":[9]}' > "$STUB/body"
run; expect_rc0; json "$APP_DIR/config.json" 'd == {"a": {"x": 1, "y": 3}, "l": [9]}'

setup no_version_pinned pinned; run; expect_failure
setup bad_mode newest 1; run; expect_failure
setup imds_down pinned 1; touch "$STUB/imds_down"; run; expect_failure
setup aws_fails pinned 1; touch "$STUB/aws_fails"; run; expect_failure
setup empty_body latest; : > "$STUB/body"; run; expect_failure
setup invalid_json pinned 1; echo '{oops' > "$STUB/body"; run; expect_failure
setup array_root pinned 1; echo '[1]' > "$STUB/body"; run; expect_failure

[ "$FAILS" -eq 0 ] && { echo "OK: fetch-config.sh"; exit 0; }
echo "$FAILS failure(s)"; exit 1
