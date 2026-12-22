#!/usr/bin/env bash
# Fetch config from AppConfig, merge it over base.json and install it.
# Usage: fetch-config.sh [VERSION]   (VERSION overrides the tag in pinned mode)
set -euo pipefail

APP_DIR=${APP_DIR:-/etc/poc-app}
IMDS_URL=${IMDS_URL:-http://169.254.169.254}
PYTHON=${PYTHON:-python3}
VERSION_ARG=${1:-}

log() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) fetch-config: $*" >&2; }
die() { log "ERROR: $*"; exit 1; }

log "start $(date -u +%Y-%m-%dT%H:%M:%SZ)"

WORK=$(mktemp -d "$APP_DIR/.fetch.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
trap 'log "ERROR: failed at line $LINENO"' ERR

TOKEN=$(curl -sf -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 300' "$IMDS_URL/latest/api/token") \
  || die "cannot get an IMDSv2 token"

# Prints the metadata value, or nothing if it does not exist (404).
imds() {
  local code
  code=$(curl -s -o "$WORK/imds" -w '%{http_code}' -H "X-aws-ec2-metadata-token: $TOKEN" \
    "$IMDS_URL/latest/meta-data/$1") || die "cannot reach instance metadata"
  case "$code" in
    200) cat "$WORK/imds" ;;
    404) ;;
    *) die "instance metadata returned $code for $1" ;;
  esac
}
tag() { imds "tags/instance/appconfig-$1"; }

ENABLED=$(tag enabled)
if [ "$ENABLED" != "true" ]; then
  log "appconfig-enabled is not true, skipping"
  exit 0
fi

APP=$(tag app)
ENVIRONMENT=$(tag env)
PROFILE=$(tag profile)
MODE=$(tag mode)
REGION=$(imds placement/region)
[ -n "$APP" ] && [ -n "$ENVIRONMENT" ] && [ -n "$PROFILE" ] && [ -n "$REGION" ] \
  || die "missing app, env or profile tag, or region"

# Reads one key from a JSON file; empty if absent.
json_key() {
  "$PYTHON" -c 'import json,sys; sys.stdout.write(str(json.load(open(sys.argv[1])).get(sys.argv[2]) or ""))' "$1" "$2"
}

VERSION=""
case "$MODE" in
  pinned)
    VERSION=${VERSION_ARG:-$(tag version)}
    [[ "$VERSION" =~ ^[0-9]+$ ]] || die "pinned mode needs a numeric version, got '$VERSION'"
    aws appconfig get-hosted-configuration-version --region "$REGION" \
      --application-id "$APP" --configuration-profile-id "$PROFILE" \
      --version-number "$VERSION" "$WORK/fetched.json" > "$WORK/response.json"
    ;;
  latest)
    [ -z "$VERSION_ARG" ] || log "latest mode: ignoring version argument $VERSION_ARG"
    aws appconfigdata start-configuration-session --region "$REGION" \
      --application-identifier "$APP" --environment-identifier "$ENVIRONMENT" \
      --configuration-profile-identifier "$PROFILE" > "$WORK/session.json"
    SESSION=$(json_key "$WORK/session.json" InitialConfigurationToken)
    aws appconfigdata get-latest-configuration --region "$REGION" \
      --configuration-token "$SESSION" "$WORK/fetched.json" > "$WORK/response.json"
    ;;
  *) die "appconfig-mode must be pinned or latest, got '$MODE'" ;;
esac

[ -s "$WORK/fetched.json" ] || die "AppConfig returned an empty configuration"
LABEL=$(json_key "$WORK/response.json" VersionLabel)

"$PYTHON" - "$APP_DIR/base.json" "$WORK" "$MODE" "$LABEL" "$VERSION" <<'PY'
import json, sys, datetime

base_path, work, mode, label, version = sys.argv[1:]

def load(path):
    with open(path, encoding="utf-8-sig") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        sys.exit("%s is not a JSON object" % path)
    return data

def merge(base, over):
    out = dict(base)
    for key, value in over.items():
        if isinstance(value, dict) and isinstance(out.get(key), dict):
            out[key] = merge(out[key], value)
        else:
            out[key] = value
    return out

def save(name, data):
    with open(work + "/" + name, "w", encoding="utf-8") as f:
        json.dump(data, f)

save("config.json", merge(load(base_path), load(work + "/fetched.json")))
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
save("config.meta", {"mode": mode, "label": label,
                     "version": int(version) if version else None, "fetchedAt": now})
PY

# The app runs as an unprivileged user; rename is atomic within APP_DIR.
chmod 0644 "$WORK/config.json" "$WORK/config.meta"
mv -f "$WORK/config.json" "$APP_DIR/config.json"
mv -f "$WORK/config.meta" "$APP_DIR/config.meta"
log "done $(date -u +%Y-%m-%dT%H:%M:%SZ) mode=$MODE label=$LABEL version=${VERSION:-none}"
