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
  `/usr/local/bin/metube-supervised.sh` with
  `install -m 755 deploy/metube-supervised.sh /usr/local/bin/` —
  the repo copy is stored non-executable), which then runs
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

## Pinned components (not in uv.lock)

Two components live outside the Python environment. They were installed
from `latest` at build time; the exact artifacts in production are
recorded here so a rebuild or rollback is reproducible. Backups of the
installed binaries sit next to them on CT 902
(`/usr/local/bin/*.bak-20261228`, plugin tarball in `/usr/local/lib/`).

### bgutil-pot 0.8.1 (PO token provider — server binary + yt-dlp plugin)

- `/usr/local/bin/bgutil-pot` — sha256
  `e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87`
- Plugin (from the same release's `bgutil-ytdlp-pot-provider-rs.zip`),
  unzipped into `/opt/venv/lib/python3.14/site-packages/yt_dlp_plugins/`.
- Install recipe (tag pinned — do not float on `latest`):

  ```sh
  curl -fL -o /usr/local/bin/bgutil-pot \
    "https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/0.8.1/bgutil-pot-linux-x86_64"
  chmod +x /usr/local/bin/bgutil-pot
  curl -fL -o /tmp/bgutil.zip \
    "https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/0.8.1/bgutil-ytdlp-pot-provider-rs.zip"
  unzip -q -o /tmp/bgutil.zip -d /opt/venv/lib/python3.14/site-packages/yt_dlp_plugins
  ```

- The binary and the plugin are one artifact pair: upgrade both
  together, then restart `bgutil-pot.service` **and** `metube.service`.
  A venv rebuild or `uv sync --prune` silently deletes the plugin —
  check for it after any sync (see the update flow above).
- `bgutil-pot.service` binds `--host 127.0.0.1`: the only consumers
  (the plugin and `app/subscriptions.py`) are loopback. Nothing off-box
  needs port 4416.
- Upstream cadence note (Dec 2026): 0.8.1 (2026-03-12) is the latest
  release after a long quiet stretch. If YouTube changes BotGuard and
  the provider stalls, recovery waits on that upstream — there is no
  local workaround besides cookies or a different provider.

### ffmpeg n8.1.4 (BtbN FFmpeg-Builds, branch 8.1)

- `ffmpeg version n8.1.4-54-gc9f829d653-20261228`
- `/usr/local/bin/ffmpeg` — sha256
  `7d99bad0c66168e4b0bba11d8cbc9bd5b5b29a7c6f9ff1e8398e661970c416de`
- `/usr/local/bin/ffprobe` — sha256
  `e96cc081eed2a176e98370feb274d64a29b9e8188cabb74e0c21cc262176aa28`
- Recipe (the `latest` URL floats within the 8.1 branch; the checksums
  above identify the exact installed build):

  ```sh
  curl -fL "https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-n8.1-latest-linux64-gpl-8.1.tar.xz" \
    | tar -xJ -C /usr/local/bin --strip-components=2 --wildcards '*/bin/ffmpeg' '*/bin/ffprobe'
  ```

  The static 8.1 build is required: distro ffmpeg 7.1 cannot seek into
  YouTube's HLS formats (upstream issue #1092).

## Service hardening (CT 902 units)

Both units run with `NoNewPrivileges=true`, `PrivateTmp=true`,
`ProtectSystem=full`. `bgutil-pot.service` also has
`ProtectHome=true`. `metube.service` uses `ProtectHome=read-only`,
not `true`: the venv's interpreter is a symlink into
`/root/.local/share/uv/python/…`, so an inaccessible `/root` breaks
Python itself (learned live — the service crash-looped until this was
relaxed). Its uv cache is redirected with
`UV_CACHE_DIR=/var/tmp/uv-cache` since `/root` is read-only.

**Deliberate residual: the services still run as root, and CT 902's
mp0 mount exposes the whole `/vault/public` share.** Downloads and
state are root-owned (host uid 100000) and CT 501's Samba serves them
world-read with no `force user`; a dedicated service user would change
the ownership of everything the SMB side serves and needs an
end-to-end proof (test download + SMB read-back) before it is safe to
flip. Until that supervised change happens, the exposure is capped by
the unprivileged CT itself: in-CT root is host uid 100000, so a
compromise reaches the media library, not the host. Narrowing mp0 to
just `Media/YouTube` belongs to the same supervised change.
