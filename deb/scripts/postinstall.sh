#!/bin/sh
set -e

if ! getent passwd labeler >/dev/null; then
    # No home directory: the service's state lives in /var/lib/labeler, which
    # systemd creates and owns on its behalf. /nonexistent is the Debian
    # convention for a system user without one.
    adduser --system --group --home /nonexistent --no-create-home \
        --gecos "Label designer" labeler
fi

systemctl daemon-reload
systemctl enable labeler.service

# Starting fails if something else already holds the port, most likely a web
# server installed alongside. Say so rather than failing the install, which
# would leave the package half-configured over a problem it did not cause.
#
# systemctl restart succeeds as soon as the process is launched, so it cannot
# tell. Give it a moment to take the port or give up, then look.
systemctl restart labeler.service || true
sleep 2
if ! systemctl is-active --quiet labeler.service; then
    echo "labeler: the service is not running. Is something else using port 80?" >&2
    echo "labeler: see: journalctl -u labeler" >&2
fi
