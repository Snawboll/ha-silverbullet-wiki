#!/bin/bash
# Keep the wiki folder in step with a (private) GitHub repository.
#
#   wiki-sync.sh init   once at start: set up git; fill an empty wiki folder from GitHub
#   wiki-sync.sh once   one sync: commit local edits, merge GitHub's, push
#   wiki-sync.sh loop   sync every git_interval_minutes, for ever (never exits)
#
# The git folder lives in the app's own storage, not among the pages: GIT_DIR is
# $SYNC_DATA/wiki.git and the work tree is the wiki folder.
#
# Conflicts (the same page changed in SilverBullet and on GitHub between syncs):
# the SilverBullet version stays on the page, and GitHub's is saved next to it as
# "<page> (conflict from GitHub <time>).md". Nothing is force-pushed, ever.
#
# The token is read from the app's options when git needs it and never stored.
#
# Environment (for tests): OPTIONS (default /data/options.json),
# SYNC_DATA (default /data), SPACE_DIR (default /share/<space_folder>).

set -uo pipefail

OPTIONS="${OPTIONS:-/data/options.json}"
SYNC_DATA="${SYNC_DATA:-/data}"
SPACE_DIR="${SPACE_DIR:-/share/$(jq -r '.space_folder // "wiki"' "$OPTIONS")}"
export GIT_DIR="$SYNC_DATA/wiki.git"
export GIT_WORK_TREE="$SPACE_DIR"
export GIT_TERMINAL_PROMPT=0

opt() { jq -r --arg k "$1" --arg d "$2" '.[$k] // $d | tostring' "$OPTIONS"; }
log() { echo "[wiki-sync] $*"; }

BRANCH="$(opt git_branch main)"
REPO="$(opt git_repo "")"
case "$REPO" in
  "") REMOTE="" ;;
  https://* | file://* | /*) REMOTE="$REPO" ;;
  *) REMOTE="https://github.com/${REPO%.git}.git" ;;   # owner/name
esac

enabled() { [ "$(opt git_sync false)" = "true" ] && [ -n "$REMOTE" ]; }

# Hand git the token only when it asks, straight from the options file.
credential_helper='!f() { test "$1" = get || exit 0; echo username=x-access-token; echo "password=$(jq -r ".git_token // \"\"" "'"$OPTIONS"'")"; }; f'

g() { git -c credential.helper= -c "credential.helper=$credential_helper" "$@"; }

page_count() { find "$SPACE_DIR" -name '*.md' ! -path '*/.*' 2>/dev/null | wc -l; }

setup() {
  if [ ! -d "$GIT_DIR" ]; then
    git init -q -b "$BRANCH" || return 1
    log "Started a git folder in $GIT_DIR"
  fi
  git config user.name "$(opt git_author_name "Wiki (Home Assistant)")"
  git config user.email "wiki@homeassistant.local"
  git config core.autocrlf false
  git config core.quotepath false
  git config merge.renames true
  if git remote get-url origin >/dev/null 2>&1; then
    git remote set-url origin "$REMOTE"
  else
    git remote add origin "$REMOTE"
  fi
  # SilverBullet's own files and anything hidden stay out of the repository.
  mkdir -p "$GIT_DIR/info"
  printf '%s\n' '.*' '_plug/' '*.db' '*.db-*' > "$GIT_DIR/info/exclude"
}

remote_has_branch() { g ls-remote --exit-code --heads origin "$BRANCH" >/dev/null 2>&1; }

fetch() {
  g fetch -q origin "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"
}

commit_local() {
  # Guard: an empty or missing wiki folder must never become "delete every page".
  if git rev-parse -q --verify HEAD >/dev/null && [ "$(page_count)" -eq 0 ] \
     && [ -n "$(git ls-tree -r --name-only HEAD | grep '\.md$' | head -1)" ]; then
    log "The wiki folder has no pages but the repository does. Not committing (is /share mounted?)"
    return 1
  fi
  git add -A
  if ! git diff --cached --quiet 2>/dev/null || ! git rev-parse -q --verify HEAD >/dev/null; then
    git commit -q -m "Wiki edits in Home Assistant, $(date '+%Y-%m-%d %H:%M')" && log "Committed local edits"
  fi
  return 0
}

conflict_name() {
  local path="$1" stamp="$2" base ext
  case "$path" in
    *.*) base="${path%.*}"; ext=".${path##*.}" ;;
    *) base="$path"; ext="" ;;
  esac
  echo "$base (conflict from GitHub $stamp)$ext"
}

merge_remote() {
  git rev-parse -q --verify "refs/remotes/origin/$BRANCH" >/dev/null || return 0
  if git merge-base --is-ancestor "origin/$BRANCH" HEAD 2>/dev/null; then
    return 0   # nothing new on GitHub
  fi
  if git merge -q --no-edit --allow-unrelated-histories "origin/$BRANCH" >/dev/null 2>&1; then
    log "Merged changes from GitHub"
    return 0
  fi
  if [ -z "$(git diff --name-only --diff-filter=U)" ]; then
    # Refused before starting (e.g. a page was saved mid-sync): try again next time.
    git merge --abort >/dev/null 2>&1
    log "Merge didn't start; will try again next sync"
    return 1
  fi
  local stamp path copy
  stamp="$(date '+%Y-%m-%d %H%M')"
  while IFS= read -r -d '' path; do
    if git cat-file -e ":2:$path" 2>/dev/null; then
      git checkout --ours -- "$path"   # the SilverBullet version stays on the page
      if git cat-file -e ":3:$path" 2>/dev/null; then
        copy="$(conflict_name "$path" "$stamp")"
        git show ":3:$path" > "$SPACE_DIR/$copy"
        log "Conflict on '$path': GitHub's version saved as '$copy'"
      fi
    elif git cat-file -e ":3:$path" 2>/dev/null; then
      # Deleted here, changed on GitHub: keep GitHub's version rather than lose it.
      git checkout --theirs -- "$path"
      log "Conflict on '$path': deleted here but changed on GitHub, kept GitHub's version"
    else
      git rm -q --cached -- "$path" >/dev/null 2>&1
      continue
    fi
    git add -- "$path"
  done < <(git diff --name-only --diff-filter=U -z)
  git add -A
  git commit -q --no-edit && log "Merged changes from GitHub, with conflicts saved as copies"
}

push() {
  if git rev-parse -q --verify "refs/remotes/origin/$BRANCH" >/dev/null \
     && [ "$(git rev-parse HEAD)" = "$(git rev-parse "origin/$BRANCH")" ]; then
    return 0
  fi
  if g push -q origin "HEAD:refs/heads/$BRANCH" 2>"$SYNC_DATA/wiki-sync.err"; then
    log "Pushed to GitHub"
    fetch >/dev/null 2>&1
  else
    log "Push failed ($(tail -1 "$SYNC_DATA/wiki-sync.err")); will try again next sync"
    return 1
  fi
}

init() {
  enabled || { log "Git sync is off"; return 0; }
  setup || return 1
  if [ "$(page_count)" -eq 0 ] && ! git rev-parse -q --verify HEAD >/dev/null && remote_has_branch; then
    # Empty wiki folder (new install, restored without /share): start from GitHub.
    if fetch; then
      mkdir -p "$SPACE_DIR"
      git checkout -q -B "$BRANCH" "origin/$BRANCH" && log "Filled the empty wiki folder from GitHub ($(page_count) pages)"
    fi
  fi
}

once() {
  enabled || return 0
  # One sync at a time (the loop and the final sync on stop).
  # busybox flock in the image takes only -s -x -u -n: don't wait, skip this round.
  exec 9>"$SYNC_DATA/wiki-sync.lock"
  flock -n 9
  case $? in
    0) ;;
    1) log "Another sync is running; skipping this one"; return 1 ;;
    *) log "Couldn't take the sync lock (flock failed); skipping"; return 1 ;;
  esac
  [ -d "$GIT_DIR" ] || setup || return 1
  setup || return 1
  commit_local || return 1
  if remote_has_branch; then
    fetch || { log "Couldn't reach GitHub (check git_repo and git_token); will try again"; return 1; }
    merge_remote || return 1
  fi
  git rev-parse -q --verify HEAD >/dev/null || return 0
  push
}

loop() {
  enabled || { log "Git sync is off"; while true; do sleep 3600; done; }
  local minutes
  minutes="$(opt git_interval_minutes 5)"
  log "Syncing $SPACE_DIR with $REPO ($BRANCH) every $minutes minutes"
  while true; do
    ( once ) || true
    sleep "$((minutes * 60))"
  done
}

case "${1:-}" in
  init) init ;;
  once) once ;;
  loop) loop ;;
  *) echo "usage: $0 init|once|loop" >&2; exit 2 ;;
esac
