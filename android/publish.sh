#!/bin/bash
# Publish a release that's already built: the APK and manifest.json that release.sh left in the private
# folder's releases/ when it couldn't reach Cloudflare, or that were built on another machine.
#
#   bash publish.sh <versionName>      e.g. bash publish.sh 1.15.0
#
# It builds nothing and bumps nothing. It checks the manifest is for that version and that the APK matches
# the manifest's SHA-256, then puts the APK and the manifest in KV for both update channels, APK first, so
# a console never reads a manifest whose APK isn't there yet. Site or Worker changes go out separately
# (npx wrangler@4 deploy), and before this when the release depends on them.
#
# Uses wrangler's own login (npx wrangler@4 login) or CLOUDFLARE_API_TOKEN if set, and
# CLOUDFLARE_ACCOUNT_ID (from the environment or secrets.env).
set -euo pipefail

APP="$(cd "$(dirname "$0")" && pwd)"
VNAME="${1:?Usage: bash publish.sh <versionName>}"
PRIV="${DECK_PRIVATE:-$APP/../../treadmill-deck-private}"
if [ -f "$PRIV/secrets.env" ]; then set -a; . "$PRIV/secrets.env"; set +a; fi
OUT="$PRIV/releases"
APK="c1250-deck-$VNAME.apk"

[ -f "$OUT/$APK" ] || { echo "No $APK in $OUT."; exit 1; }
[ -f "$OUT/manifest.json" ] || { echo "No manifest.json in $OUT."; exit 1; }
SHA=$( (sha256sum "$OUT/$APK" 2>/dev/null || shasum -a 256 "$OUT/$APK") | cut -d' ' -f1)
python3 - "$OUT/manifest.json" "$VNAME" "$APK" "$SHA" <<'PY'
import json, sys
path, name, apk, sha = sys.argv[1:]
m = json.load(open(path))
if m.get("versionName") != name or m.get("apk") != apk:
    sys.exit("STOP: manifest.json is for %s (%s), not %s. Nothing was published." % (m.get("versionName"), m.get("apk"), name))
if m.get("sha256") != sha:
    sys.exit("STOP: %s doesn't match the manifest's SHA-256. Nothing was published." % apk)
print("Publishing %s (versionCode %s)." % (name, m.get("versionCode")))
PY

cd "$APP/.."
# Wrangler's login lasts an hour, and the first request after it lapses can be refused: try once more.
put() { npx -y wrangler@4 kv key put "$1" --path "$2" --binding REPORTS --remote >/dev/null || npx -y wrangler@4 kv key put "$1" --path "$2" --binding REPORTS --remote >/dev/null; }
if put "pub:$APK" "$OUT/$APK" && put "pub:manifest.json" "$OUT/manifest.json" \
   && put "upd:$APK" "$OUT/$APK" && put "upd:manifest.json" "$OUT/manifest.json"; then
  echo "Published $VNAME to the update channels."
else
  echo "Publishing failed (log in with npx wrangler@4 login, or set CLOUDFLARE_API_TOKEN). Nothing else changed; run this again."
  exit 1
fi
