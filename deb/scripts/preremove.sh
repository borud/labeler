#!/bin/sh
set -e

# Only on removal. An upgrade restarts the service from postinstall instead.
if [ "$1" = "remove" ]; then
    systemctl stop labeler.service || true
    systemctl disable labeler.service || true
fi
