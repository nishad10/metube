# Fork notes — nishad10/metube

Fork of [alexta69/metube](https://github.com/alexta69/metube) for the homelab.

**Deployment:** CT 902 "metube" on the Proxmox host — native install at
`/opt/metube` under systemd (`metube.service`, port 8081), no Docker.
The deployment clone's remotes: `origin` = this fork, `upstream` = alexta69/metube.

**How this fork is kept:**

- `master` carries upstream plus a small stack of our commits on top. On an
  upstream update the stack is rebased onto the new upstream, so our delta
  always stays small and visible.
- Config before code: most customization is not code. Download behaviour
  lives in `/etc/metube/ytdl-options.json` on CT 902 (1080p MP4 cap, merge
  to MP4) and is hot-reloaded by the app.
- Downloads land on the vault (`/vault/public/Media/YouTube`) and are served
  to devices by the FileServer container over SMB.

**Update flow:** fetch upstream, rebase the custom stack, restart
`metube.service`, verify with a test download.

First commit: Dec 28, 2026 — confirms the fork is wired to the CT 902 deployment.
