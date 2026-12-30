#!/usr/bin/env bash
# Post-merge deploy for the ovhGuaji VPS.
#
# Runs AS ROOT from the production checkout, triggered by the deployer
# user's SSH forced command. Updates master, re-applies the host-side
# containment controls, rebuilds the stack and re-runs the smoke suite.
# On smoke failure it rolls back to the previous commit.
#
# Never reads or prints .env: docker compose loads it by itself from
# --project-directory.
set -euo pipefail
export LC_ALL=C

REPO=/var/www/guajilodev/owasp-top-ten-labs
BASE=http://127.0.0.1:8081

compose() {
    docker compose -f "$REPO/docker-compose.yml" --project-directory "$REPO" "$@"
}

# The forced command starts in the deployer's home; the containment
# scripts walk the tree with relative paths, so anchor here first.
cd "$REPO"

PREV_COMMIT=$(git -C "$REPO" rev-parse HEAD)
git -C "$REPO" fetch origin master
git -C "$REPO" checkout -q -B master origin/master

# Host-side containment controls (idempotent).
"$REPO"/vps-permissions.sh apply
"$REPO"/vps-permissions.sh verify
# The firewall is applied at boot by its systemd unit; only prove it holds.
"$REPO"/vps-firewall.sh verify

compose up -d --build

if bash "$REPO"/scripts/smoke-test.sh "$BASE"; then
    printf 'DEPLOY OK %s\n' "$(git -C "$REPO" rev-parse --short HEAD)"
else
    printf 'Smoke suite failed; rolling back to %s\n' "$PREV_COMMIT"
    git -C "$REPO" reset --hard "$PREV_COMMIT"
    compose up -d --build
    echo ROLLBACK
    exit 1
fi
