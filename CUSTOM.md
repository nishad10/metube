# Fork notes — nishad10/metube

Fork of [alexta69/metube](https://github.com/alexta69/metube) for the homelab.

**Deployment:** CT 902 "metube" on the Proxmox host — native install at
`/opt/metube` under systemd (`metube.service`, port 8081), no Docker.
The deployment clone's remotes: `origin` = this fork, `upstream` = alexta69/metube.

**How this fork is kept:**

- `master` carries upstream plus a small stack of our commits on top. On an
  upstream update the stack is rebased onto the new upstream, so our delta
  always stays small and visible.
- In the CT clone, `master` tracks `origin/master`. The `upstream` remote's
  push URL is deliberately disabled (`no-push://disabled`) — upstream is
  fetch-only; a bare `git push` in the CT can never target alexta69/metube.
- Config before code: most customization is not code. Download behaviour
  lives in `/etc/metube/ytdl-options.json` on CT 902 and is hot-reloaded by
  the app (no restart needed).
- Downloads land on the vault (in-CT path `/mnt/vaultpublic/Media/YouTube`,
  host path `/vault/public/Media/YouTube`) and are served to devices by the
  FileServer container (CT 501) over SMB.

## Download format (why the options file looks like that)

`/etc/metube/ytdl-options.json`:

```json
{"format": "bv*[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/b", "merge_output_format": "mp4"}
```

The `vcodec^=avc1` filter is the point. Filtering on container alone
(`[ext=mp4]`) is not enough: YouTube's MP4 bucket holds avc1, av01 (AV1)
and vp09 (VP9) side by side, and yt-dlp's default sorting ranks AV1/VP9
above H.264 — so every download landed as AV1/VP9-in-MP4, which Apple
devices won't play locally. The codec filter pins H.264 + AAC in an MP4
container at up to 1080p, i.e. native playback on iPad/iPhone/Mac.
Note the options file's `format` overrides the web UI's format/quality
pickers (the file is spread after them in `app/ytdl.py`), so this string
*is* the effective format policy for every download.

## yt-dlp updates (nightly, automatic)

yt-dlp breaks on a weeks cadence when YouTube changes things, and its
own guidance is to run the nightly build. The native install mirrors
upstream's Docker entrypoint contract:

- `metube.service` sets `YTDL_NIGHTLY_UPDATE_TIME=08:30` (CT clock is
  UTC; 08:30 UTC = 03:30 ET). At that time the app exits with code 42 to
  request an update restart.
- The unit's ExecStart is a supervised wrapper,
  `deploy/metube-supervised.sh` (installed at
  `/usr/local/bin/metube-supervised.sh`), which then runs
  `uv pip install --python /opt/venv -U --pre "yt-dlp[default,curl-cffi,deno]"`
  (upstream's exact package spec) and relaunches the app. It also
  upgrades once at service startup.
- **Never set `YTDL_NIGHTLY_UPDATE_TIME` without the wrapper.** The app
  would exit 42 daily, systemd would restart it with the same yt-dlp,
  and the logs would claim an update was requested while nothing changed.
- **Known tradeoff:** between MeTube updates the venv deliberately
  drifts from `uv.lock` for the yt-dlp package (nightly ≠ locked). The
  next `uv sync --frozen` silently resets yt-dlp to the locked version;
  the following nightly cycle (or service restart) re-upgrades it. This
  drift is expected — it is not corruption.
- Manual alternative (lock-bump): in a working clone run
  `uv lock --upgrade-package yt-dlp`, commit `uv.lock`, push, then in
  the CT pull + `UV_PROJECT_ENVIRONMENT=/opt/venv uv sync --frozen --no-dev`
  + restart. Slower, but keeps the venv exactly at the lock.

## Updating MeTube itself (upstream release)

1. In a working clone: `git fetch upstream`, rebase our stack onto the
   new `upstream/master`.
2. **Push the rebased stack to `origin`** (`git push --force-with-lease
   origin master`) — a rebase rewrites our commits; skipping this step
   leaves the CT and GitHub permanently diverged.
3. In CT 902: `cd /opt/metube && git pull`.
4. If `pyproject.toml`/`uv.lock` changed:
   `UV_PROJECT_ENVIRONMENT=/opt/venv uv sync --frozen --no-dev`
   — a bare restart runs the old venv against new code. Afterwards
   verify the bgutil yt-dlp plugin still exists in
   `/opt/venv/lib/python3.14/site-packages/yt_dlp_plugins/` (a venv
   rebuild or `uv sync --prune` can delete it; reinstall per the pinned
   components section below if missing).
5. If `ui/` changed, rebuild the UI:
   `cd /opt/metube/ui && CI=true pnpm install && pnpm run build`
   — a restart alone serves the stale `ui/dist`.
6. `systemctl restart metube.service`, then verify with a real test
   download and ffprobe it (video must be `h264`, audio `aac`).

First commit: Dec 28, 2026 — confirms the fork is wired to the CT 902 deployment.
