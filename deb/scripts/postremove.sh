#!/bin/sh
set -e

# The database in /var/lib/labeler and the labeler user are left in place, even
# on purge: they hold labels someone made, and reinstalling should find them.
systemctl daemon-reload || true
