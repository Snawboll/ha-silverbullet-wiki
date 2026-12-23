#!/bin/bash
set -euo pipefail

OPTIONS=/data/options.json
SPACE_DIR="/share/$(jq -r '.space_folder // "wiki"' "$OPTIONS")"
DISABLE_SW="$(jq -r '.disable_service_worker // false' "$OPTIONS")"
SB_DATA=/data/silverbullet   # server settings, kept in the app's own storage

mkdir -p "$SPACE_DIR" "$SB_DATA"

# The Ingress path (/api/hassio_ingress/<token>) is fixed per install; read it each start.
INGRESS_ENTRY="$(curl -fsS -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
  http://supervisor/addons/self/info | jq -r '.data.ingress_entry')"
case "$INGRESS_ENTRY" in
  /api/hassio_ingress/*) ;;
  *) echo "[wiki] Could not read the Ingress path from the Supervisor (got: '$INGRESS_ENTRY')" >&2; exit 1 ;;
esac
INGRESS_ENTRY="${INGRESS_ENTRY%/}"
echo "[wiki] Ingress path: $INGRESS_ENTRY"

# Git sync (optional): set up, and fill an empty folder from GitHub before anything else.
/wiki-sync.sh init || echo "[wiki] Git sync setup failed; the wiki runs without it" >&2

# First run on an empty folder: copy the starter pages in.
if [ -z "$(find "$SPACE_DIR" -name '*.md' -print -quit)" ]; then
  echo "[wiki] Empty space folder, adding starter pages to $SPACE_DIR"
  cp -r /seed/. "$SPACE_DIR/"   # busybox cp -n copies nothing here
fi
echo "[wiki] Pages in $SPACE_DIR: $(find "$SPACE_DIR" -name '*.md' | wc -l)"

# SilverBullet 3 is configured by spaces.json and users.json in its data folder.
# users.json = {} means no SilverBullet accounts: the Home Assistant login is the gate.
[ -f "$SB_DATA/users.json" ] || echo '{}' > "$SB_DATA/users.json"
[ -f "$SB_DATA/space-id" ] || cat /proc/sys/kernel/random/uuid > "$SB_DATA/space-id"
SPACE_ID="$(cat "$SB_DATA/space-id")"

# Page links through the Home Assistant panel (see ha-panel-bridge.js): a small script in the
# head of every page. Off with ha_page_links: false.
HEAD_HTML=""
if [ "$(jq -r 'if .ha_page_links == false then "false" else "true" end' "$OPTIONS")" = "true" ]; then
  HEAD_HTML="<script>$(cat /ha-panel-bridge.js)</script>"
  echo "[wiki] Page links through the Home Assistant panel: on"
fi

if [ -f "$SB_DATA/spaces.json" ]; then
  # Keep any settings changed later, but always match the current path, folder and head script.
  jq --arg id "$SPACE_ID" --arg prefix "$INGRESS_ENTRY" --arg folder "$SPACE_DIR" --arg head "$HEAD_HTML" \
    '.[$id] = ((.[$id] // {name: "Wiki"}) + {folder: $folder, binding: {prefix: $prefix}, access: "write", headHtml: $head})' \
    "$SB_DATA/spaces.json" > "$SB_DATA/spaces.json.new"
  mv "$SB_DATA/spaces.json.new" "$SB_DATA/spaces.json"
else
  jq -n --arg id "$SPACE_ID" --arg prefix "$INGRESS_ENTRY" --arg folder "$SPACE_DIR" --arg head "$HEAD_HTML" \
    '{($id): {name: "Wiki", folder: $folder, binding: {prefix: $prefix}, access: "write", headHtml: $head}}' \
    > "$SB_DATA/spaces.json"
fi
chmod 600 "$SB_DATA/spaces.json" "$SB_DATA/users.json"

# Optional, for testing only: let one extra internal address in. Leave empty normally.
TEST_ALLOW_IP="$(jq -r '.test_allow_ip // ""' "$OPTIONS")"
TEST_ALLOW=""
if [[ "$TEST_ALLOW_IP" =~ ^172\.30\.(32|33)\.[0-9]{1,3}$ ]]; then
  TEST_ALLOW="allow ${TEST_ALLOW_IP};"
  echo "[wiki] Test access allowed from ${TEST_ALLOW_IP} (clear test_allow_ip when done)"
fi
sed -e "s|__INGRESS_ENTRY__|${INGRESS_ENTRY}|g" -e "s|__TEST_ALLOW__|${TEST_ALLOW}|" \
  /etc/nginx/silverbullet.conf.tpl > /etc/nginx/silverbullet.conf

export SB_HOSTNAME=127.0.0.1
export SB_PORT=3000
export SB_FOLDER="$SB_DATA"
unset SB_URL_PREFIX   # ignored by SilverBullet 3; the space binding carries the path
export SB_UPDATE_CHECK=0
if [ "$DISABLE_SW" = "true" ]; then export SB_DISABLE_SERVICE_WORKER=1; fi

# On stop, push the last edits if git sync is on (briefly: the Supervisor won't wait long).
stop() {
  trap - TERM INT
  timeout 8 /wiki-sync.sh once || true
  kill 0
}
trap stop TERM INT

nginx -c /etc/nginx/silverbullet.conf -g 'daemon off;' &
/silverbullet "$SB_DATA" &
# Detached, so `wait -n` below watches only nginx and SilverBullet. Same process group,
# so `kill 0` still stops it.
( /wiki-sync.sh loop & )

# If either process stops, stop the app so the Supervisor shows it.
wait -n
echo "[wiki] A process exited, stopping" >&2
kill 0
