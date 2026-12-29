#!/bin/sh
# metube-supervised.sh — native (non-Docker) mirror of upstream's
# docker-entrypoint.sh supervision contract:
#
#   * Run MeTube. When it exits 42 — its scheduled "restart for a yt-dlp
#     update" request, driven by YTDL_NIGHTLY_UPDATE_TIME — upgrade
#     yt-dlp to the nightly channel and relaunch.
#   * When YTDL_NIGHTLY_UPDATE_TIME is set, also upgrade yt-dlp once at
#     startup, like the Docker entrypoint does.
#   * Forward a stop signal to MeTube once, then exit with MeTube's own
#     exit status, so a clean stop says so (and systemd's
#     Restart=on-failure leaves it stopped).
#
# YTDL_NIGHTLY_UPDATE_TIME must never be set without this wrapper: the
# app would exit 42 on schedule, systemd would restart it with the same
# yt-dlp, and the loop would repeat daily while the logs claim an
# update was requested.
#
# Installed on CT 902 at /usr/local/bin/metube-supervised.sh;
# metube.service runs this instead of app/main.py directly.
# Source of truth: deploy/metube-supervised.sh in the fork repo.

APP_DIR=/opt/metube
VENV=/opt/venv
UV=/usr/local/bin/uv
# Upstream's exact package spec (docker-entrypoint.sh do_upgrade()).
YTDL_SPEC="yt-dlp[default,curl-cffi,deno]"

cd "$APP_DIR" || exit 1

do_upgrade() {
    echo "Upgrading yt-dlp to nightly channel..."
    if ! "$UV" pip install --python "$VENV" -U --pre "$YTDL_SPEC"; then
        echo "Warning: yt-dlp nightly upgrade failed; continuing with existing installation"
        return 1
    fi
    echo "yt-dlp nightly upgrade complete: $("$VENV"/bin/yt-dlp --version)"
    return 0
}

if [ -n "${YTDL_NIGHTLY_UPDATE_TIME}" ]; then
    echo "YTDL_NIGHTLY_UPDATE_TIME is set to ${YTDL_NIGHTLY_UPDATE_TIME}; upgrading yt-dlp on startup"
    do_upgrade || true
fi

while true; do
    "$VENV"/bin/python3 app/main.py &
    child_pid=$!
    trap 'kill -TERM "$child_pid" 2>/dev/null' TERM INT
    wait "$child_pid"
    exit_code=$?
    # A trapped signal ends the wait at once, with MeTube still shutting
    # down: wait until it is gone, and take its status, not the signal's.
    while kill -0 "$child_pid" 2>/dev/null; do
        wait "$child_pid"
        exit_code=$?
    done
    trap - TERM INT
    if [ "$exit_code" -eq 42 ]; then
        echo "MeTube requested yt-dlp update restart (exit 42)"
        do_upgrade || true
        continue
    fi
    exit "$exit_code"
done
