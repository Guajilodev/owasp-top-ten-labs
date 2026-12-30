#!/usr/bin/env bash
# Host-side filesystem containment for the labot10 checkout (VPS ovhGuaji).
#
# The web container runs as www-data (uid/gid 33), the same ids as the
# host's www-data user/group. If the checkout keeps setgid+group-write
# bits, a webshell inside the container can write host files (code,
# uploads, .env) and survive `docker compose down/up`. This script pins
# the checkout so the ONLY host path the container can write is
# src/a09_logging_failures/log.txt (the A09 logging lab).
#
# Usage (on the VPS, as root, from the repo root):
#   ./vps-permissions.sh apply   # normalize + pin permissions (idempotent)
#   ./vps-permissions.sh verify  # re-check; nonzero exit on any mismatch
#
# .env is NEVER read or printed here; only chmod/chown/stat on the path.
#
# Executable files keep their exec bit (0755) instead of 0644:
# vps-firewall.sh is the ExecStart binary of vps-firewall.service.
# Group/other write and setgid are removed everywhere regardless.
#
# .git/ is skipped: git stores its objects read-only (0444) by design,
# and rewriting them would make verify fail after every git pull.

set -euo pipefail

LOG_FILE="src/a09_logging_failures/log.txt"
ENV_FILE=".env"

require_repo_root() {
  if [ ! -f docker-compose.yml ] || [ ! -f vps-firewall.sh ]; then
    echo "ERROR: run from the repo root (docker-compose.yml + vps-firewall.sh expected)." >&2
    exit 1
  fi
}

apply() {
  require_repo_root
  if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: apply needs root (chown/chmod of the whole checkout)." >&2
    exit 1
  fi
  if [ ! -f "$LOG_FILE" ]; then
    # Untracked runtime data: absent on a fresh clone, and the single-file
    # bind in docker-compose.yml would make Docker create a DIRECTORY
    # named log.txt. Create the (empty) file first.
    touch "$LOG_FILE"
  fi

  # 1. Whole checkout: dirs 0755, files 0644 (0755 keeps exec bits, see
  #    header). This strips setgid and group/other write everywhere.
  #    Setgid needs an explicit g-s pass: numeric chmod does not reliably
  #    clear it through some bind-mount layers (seen on virtiofs).
  find . ! -path "./.git/*" -perm -2000 -exec chmod g-s {} +
  find . ! -path "./.git/*" -type d -exec chmod 0755 {} +
  find . ! -path "./.git/*" -type f ! -perm -0100 -exec chmod 0644 {} +
  find . ! -path "./.git/*" -type f -perm -0100 -exec chmod 0755 {} +

  # 2. The only host path the container must write: the A09 log.
  chown 33:33 "$LOG_FILE"
  chmod 0644 "$LOG_FILE"

  # 3. .env carries DB credentials: root-owned, 0600 (owner/mode only;
  #    its contents are never touched).
  if [ ! -f "$ENV_FILE" ]; then
    echo "ERROR: $ENV_FILE not found. Create it first (cp .env.example $ENV_FILE) and re-run." >&2
    exit 1
  fi
  chown root:root "$ENV_FILE"
  chmod 0600 "$ENV_FILE"

  echo "OK: permissions applied."
  verify
}

verify() {
  require_repo_root
  local bad=""
  local mode

  # Dirs must be exactly 0755 (no setgid/sticky, no group/other write).
  while IFS= read -r line; do
    bad="${bad}  dir  not 0755: ${line}"$'\n'
  done < <(find . ! -path "./.git/*" -type d -exec stat -c '%a %n' {} + | awk '$1 != "755"')

  # Files must be 0644, or 0755 if they carry an exec bit.
  while IFS= read -r line; do
    bad="${bad}  file not 0644/0755: ${line}"$'\n'
  done < <(find . ! -path "./.git/*" -type f ! -path "./$ENV_FILE" -exec stat -c '%a %n' {} + | awk '$1 != "644" && $1 != "755"')

  # log.txt: owned by the container user, plain 0644.
  mode="$(stat -c '%u %g %a' "$LOG_FILE" 2>/dev/null || echo missing)"
  if [ "$mode" != "33 33 644" ]; then
    bad="${bad}  $LOG_FILE must be uid:gid 33:33 mode 0644 (got: $mode)"$'\n'
  fi

  # .env: present, root:root, 0600.
  mode="$(stat -c '%u %g %a' "$ENV_FILE" 2>/dev/null || echo missing)"
  if [ "$mode" != "0 0 600" ]; then
    bad="${bad}  $ENV_FILE must be root:root mode 0600 (got: $mode)"$'\n'
  fi

  if [ -n "$bad" ]; then
    echo "FAIL: permission mismatches:" >&2
    printf '%s' "$bad" >&2
    exit 1
  fi
  echo "OK: permissions verified."
}

case "${1:-}" in
  apply)  apply ;;
  verify) verify ;;
  *) echo "Usage: $0 {apply|verify}"; exit 1 ;;
esac
