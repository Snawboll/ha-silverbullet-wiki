#!/bin/bash
# Exercise wiki-sync.sh against a local bare repository standing in for GitHub.
# Run: bash tests/sync_test.sh   (needs git and jq)
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SYNC="$HERE/silverbullet_wiki/wiki-sync.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export SYNC_DATA="$T/data" SPACE_DIR="$T/share/wiki" OPTIONS="$T/data/options.json"
mkdir -p "$SYNC_DATA" "$SPACE_DIR"
# The add-on image's busybox flock takes only [-sxun]: make the tests use one as strict.
REAL_FLOCK="$(command -v flock)"
mkdir -p "$T/bin"
cat > "$T/bin/flock" <<SHIM
#!/bin/sh
for a in "\$@"; do case "\$a" in -[!sxun]*) echo "flock: unrecognized option: \${a#-}" >&2; exit 1;; esac; done
exec "$REAL_FLOCK" "\$@"
SHIM
chmod +x "$T/bin/flock"
export PATH="$T/bin:$PATH"
git init -q --bare -b main "$T/remote.git"
jq -n --arg r "file://$T/remote.git" \
  '{space_folder:"wiki", git_sync:true, git_repo:$r, git_token:"", git_branch:"main", git_interval_minutes:5}' > "$OPTIONS"

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok - $*"; }
sync() { "$SYNC" once >"$T/log" 2>&1 || { cat "$T/log"; return 1; }; }
claude() { # a clone of "GitHub" that edits from the other side
  ( cd "$T/claude" && git -c user.name=Claude -c user.email=c@x "$@" ) >/dev/null
}

# 1. Existing pages, empty repository: the first sync pushes them all.
mkdir -p "$SPACE_DIR/Home Assistant" "$SPACE_DIR/_plug" "$SPACE_DIR/.cache"
echo "# Home" > "$SPACE_DIR/index.md"
echo "# Spec v1" > "$SPACE_DIR/Home Assistant/Jobs system specification.md"
echo "x" > "$SPACE_DIR/_plug/core.plug.js"
echo "x" > "$SPACE_DIR/.cache/a"
"$SYNC" init >/dev/null
sync
git clone -q "$T/remote.git" "$T/claude"
[ -f "$T/claude/Home Assistant/Jobs system specification.md" ] || fail "page not pushed"
[ ! -e "$T/claude/_plug" ] && [ ! -e "$T/claude/.cache" ] || fail "SilverBullet's own files pushed"
ok "first sync pushes existing pages, not SilverBullet's own files"

# 2. Claude edits on GitHub; the next sync brings it into the wiki folder.
echo "# Spec v2" > "$T/claude/Home Assistant/Jobs system specification.md"
echo "# New" > "$T/claude/New page.md"
claude commit -qam "Spec v2" && claude add -A && claude commit -qm "New page" && claude push -q
sync
grep -q "Spec v2" "$SPACE_DIR/Home Assistant/Jobs system specification.md" || fail "GitHub edit not pulled"
[ -f "$SPACE_DIR/New page.md" ] || fail "new page not pulled"
ok "edits on GitHub reach the wiki"

# 3. Edits on both sides, different pages: both kept.
echo "# Home, edited in SilverBullet" > "$SPACE_DIR/index.md"
claude pull -q && echo "# New, edited by Claude" > "$T/claude/New page.md" && claude commit -qam "edit" && claude push -q
sync
claude pull -q
grep -q "edited in SilverBullet" "$T/claude/index.md" || fail "local edit not pushed"
grep -q "edited by Claude" "$SPACE_DIR/New page.md" || fail "remote edit lost"
ok "edits to different pages on both sides are both kept"

# 4. Same page on both sides: SilverBullet's stays, GitHub's saved as a copy, and pushed.
echo "# Home, SilverBullet wins" > "$SPACE_DIR/index.md"
echo "# Home, Claude's version" > "$T/claude/index.md" && claude commit -qam "clash" && claude push -q
sync
grep -q "SilverBullet wins" "$SPACE_DIR/index.md" || fail "local version not kept"
copy="$(ls "$SPACE_DIR" | grep '^index (conflict from GitHub .*)\.md$')" || fail "no conflict copy"
grep -q "Claude's version" "$SPACE_DIR/$copy" || fail "conflict copy has the wrong text"
claude pull -q
[ -f "$T/claude/$copy" ] && grep -q "SilverBullet wins" "$T/claude/index.md" || fail "conflict result not pushed"
ok "a clash keeps SilverBullet's page and saves GitHub's as '$copy'"

# 5. Deleted in SilverBullet, changed on GitHub: GitHub's version is kept.
rm "$SPACE_DIR/New page.md"
echo "# New, changed again" > "$T/claude/New page.md" && claude commit -qam "change" && claude push -q
sync
grep -q "changed again" "$SPACE_DIR/New page.md" || fail "changed page lost to a delete"
ok "delete versus edit keeps the edit"

# 6. Deletions in SilverBullet reach GitHub.
rm "$SPACE_DIR/$copy"
sync
claude pull -q
[ ! -e "$T/claude/$copy" ] || fail "deletion not pushed"
ok "deleting a page in SilverBullet deletes it on GitHub"

# 7. Guard: an emptied wiki folder is never committed as "delete everything".
mv "$SPACE_DIR" "$T/moved" && mkdir -p "$SPACE_DIR"
before="$(git --git-dir="$T/remote.git" rev-parse main)"
"$SYNC" once >"$T/log" 2>&1 || true
grep -q "Not committing" "$T/log" || fail "no warning for an empty folder"
[ "$(git --git-dir="$T/remote.git" rev-parse main)" = "$before" ] || fail "empty folder pushed"
rm -rf "$SPACE_DIR" && mv "$T/moved" "$SPACE_DIR"
ok "an empty wiki folder is not pushed as deletions"

# 8. New install (empty folder, no git folder yet): init fills it from GitHub.
rm -rf "$SYNC_DATA/wiki.git" "$SPACE_DIR" && mkdir -p "$SPACE_DIR"
"$SYNC" init >"$T/log" 2>&1 || { cat "$T/log"; fail "init failed"; }
grep -q "SilverBullet wins" "$SPACE_DIR/index.md" || fail "not filled from GitHub"
sync
ok "an empty wiki folder is filled from GitHub on first start"

# 9. Unreachable GitHub: the sync fails softly and changes nothing locally.
jq '.git_repo = "file:///nonexistent/repo.git"' "$OPTIONS" > "$OPTIONS.new" && mv "$OPTIONS.new" "$OPTIONS"
echo "# Offline edit" > "$SPACE_DIR/Offline.md"
if "$SYNC" once >"$T/log" 2>&1; then fail "expected a failure"; fi
[ -f "$SPACE_DIR/Offline.md" ] || fail "local page touched"
ok "an unreachable remote fails softly"

# 10. A sync already running: the next one skips instead of waiting or failing.
jq '.git_repo = "file://'"$T"'/remote.git"' "$OPTIONS" > "$OPTIONS.new" && mv "$OPTIONS.new" "$OPTIONS"
( exec 9>"$SYNC_DATA/wiki-sync.lock"; "$REAL_FLOCK" 9; sleep 2 ) & sleep 0.3
if "$SYNC" once >"$T/log" 2>&1; then fail "expected a skip"; fi
grep -q "skipping this one" "$T/log" || { cat "$T/log"; fail "no skip message"; }
wait
sync
ok "a sync already running makes the next one skip"

# 11. Sync off: does nothing.
jq '.git_sync = false' "$OPTIONS" > "$OPTIONS.new" && mv "$OPTIONS.new" "$OPTIONS"
"$SYNC" once && ok "sync off does nothing"
echo "All sync tests passed"
