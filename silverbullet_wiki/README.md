# SilverBullet Wiki (Home Assistant app)

SilverBullet 3.0.1 as a Home Assistant sidebar tab, through Ingress.

- Pages live in `/share/wiki` (plain Markdown files). Include the Share folder in backups.
- Server settings live in the app's own storage (`/data/silverbullet`), which app backups cover.
- No SilverBullet accounts: anyone signed in to Home Assistant who can see the tab can edit.
  `panel_admin: false` shows the tab to non-admin users too.
- Nothing is published on a port. Only Home Assistant's Ingress proxy can reach it.

How it works: Ingress strips `/api/hassio_ingress/<token>` from each request. SilverBullet 3
serves the space under that path (set as the space's binding prefix in `spaces.json` at each
start), and a small nginx inside the app puts the path back before passing requests on.

Options:
- `space_folder`: the folder under `/share` for pages (default `wiki`).
- `disable_service_worker`: turn off SilverBullet's offline cache if pages go stale in the tab.
- `test_allow_ip`: testing only. Lets one internal address (172.30.32.x or 172.30.33.x) reach
  SilverBullet directly. Leave empty.
- `git_sync`, `git_repo`, `git_token`, `git_branch`, `git_interval_minutes`: see below.

## Git sync (optional)

Keeps the pages in step with a **private** GitHub repository: every change in SilverBullet is
committed, and changes made on GitHub (by you, or by Claude working on the repository) come into
the wiki. That gives the wiki a full history, an off-box copy, and a way to edit it outside Home
Assistant. Off unless `git_sync` is on.

Setup:

1. Create a private repository on GitHub, e.g. `you/household-wiki`. It can be empty.
2. Create a token: GitHub, Settings, Developer settings, Personal access tokens, Fine-grained
   tokens, Generate new token. Repository access: **Only select repositories**, that one
   repository. Permissions: **Contents: Read and write** (nothing else). Pick an expiry and put a
   reminder in your calendar: when it expires, sync stops and the log says so.
3. In the app's Configuration tab: `git_sync` on, `git_repo` `you/household-wiki`, `git_token`
   the token, then restart the app.

On the first sync the existing pages are pushed to the repository. If the wiki folder is empty
(a new install) and the repository has pages, the folder is filled from the repository instead
of the starter pages.

How it behaves:

- Every `git_interval_minutes` (default 5), and when the app stops: commit edits made in
  SilverBullet, merge what's new on GitHub, push. Edits on GitHub show in the wiki within one
  interval; reload the page if it's open.
- The same page changed in both places between syncs: the SilverBullet version stays on the page,
  and GitHub's is saved next to it as `<page> (conflict from GitHub <date time>).md`. Merge them by
  hand and delete the copy. A page deleted in SilverBullet but changed on GitHub is kept.
- Never force-pushes. If the wiki folder is found empty while the repository has pages (for
  example `/share` not mounted), nothing is committed.
- Hidden files, `_plug/` and database files stay out of the repository.
- The git folder is in the app's own storage (`/data/wiki.git`), not among the pages. The token is
  read from the options when git needs it and isn't written anywhere else.
- If GitHub can't be reached or the token is wrong, the wiki keeps working and the log says why;
  the next sync tries again.

Tests: `bash tests/sync_test.sh` runs the sync against a local repository (needs git and jq).
