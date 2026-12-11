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
