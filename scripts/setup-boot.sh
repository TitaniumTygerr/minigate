#!/bin/bash
# Installs minigate.service, which starts the stack with docker compose at boot.
# Run as root on the Pi once .env is filled (idempotent).
#
# Without it, dockerd restarts containers on its own (unless-stopped), in no
# order and ignoring depends_on/healthchecks: a service sharing wireguard's
# network namespace can start first and stay broken. ExecStop runs
# `compose stop`, so dockerd leaves the containers alone at boot and ExecStart
# brings up the default services in order.
# After a power cut ExecStop never ran: dockerd restarts everything in no
# order, and the `up -d` that follows restarts what failed.
set -e

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
UNIT_FILE="/etc/systemd/system/minigate.service"
DOCKER_BIN="$(command -v docker)"

[ -f "$REPO_DIR/.env" ] || { echo "ERROR: $REPO_DIR/.env not found."; exit 1; }
(cd "$REPO_DIR" && "$DOCKER_BIN" compose config -q) || { echo "ERROR: invalid compose config."; exit 1; }

echo "=== Writing $UNIT_FILE (repo: $REPO_DIR) ==="
cat >"$UNIT_FILE" <<EOF
[Unit]
Description=minigate (docker compose)
Requires=docker.service
After=docker.service network-online.target
Wants=network-online.target
RequiresMountsFor=/mnt/ssd

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$REPO_DIR
ExecStart=$DOCKER_BIN compose up -d
ExecStartPost=-/bin/bash $REPO_DIR/scripts/boot-update.sh
ExecStop=$DOCKER_BIN compose --profile "*" stop --timeout 120
Restart=on-failure
RestartSec=30
TimeoutStartSec=30min
TimeoutStopSec=10min

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now minigate.service
echo "=== ✅ minigate.service enabled ==="
systemctl --no-pager status minigate.service | head -n 5
