#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

#
# Register a Gitea Actions runner on this machine and run it as a systemd
# user service.  Host mode is used so jobs can reuse the installed
# development packages and the legacy Vala toolchain in
# ../shotbetter-buildenv.
#
# Create a registration token in Gitea under
# Settings -> Actions -> Runners -> Create new runner, then run:
#
#   ./tools/setup-gitea-runner.sh <registration-token>
#
# Environment overrides: GITEA_INSTANCE, GITEA_RUNNER_VERSION,
# GITEA_RUNNER_LABELS, GITEA_RUNNER_NAME.
#
set -euo pipefail

INSTANCE="${GITEA_INSTANCE:-https://git.lakiweb.net}"
RUNNER_VERSION="${GITEA_RUNNER_VERSION:-6.0.1}"
LABELS="${GITEA_RUNNER_LABELS:-debian-trixie:host,linux:host,x64:host}"
NAME="${GITEA_RUNNER_NAME:-$(hostname -s 2>/dev/null || hostname)}"

BIN_DIR="${GITEA_RUNNER_BIN_DIR:-$HOME/.local/bin}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gitea-runner"
CONFIG="$CONFIG_DIR/config.yaml"
RUNNER_FILE="$CONFIG_DIR/.runner"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/gitea-runner"

TOKEN="${GITEA_RUNNER_REGISTRATION_TOKEN:-${1:-}}"
if [ -z "$TOKEN" ]; then
    echo "usage: $0 <registration-token>" >&2
    echo "Create one under Settings -> Actions -> Runners in Gitea." >&2
    exit 2
fi

mkdir -p "$BIN_DIR" "$CONFIG_DIR" "$UNIT_DIR" "$CACHE_DIR"

if [ ! -x "$BIN_DIR/gitea-runner" ]; then
    echo "==> Downloading gitea-runner $RUNNER_VERSION"
    url="https://gitea.com/gitea/runner/releases/download/v$RUNNER_VERSION"
    curl -fsSL -o "$BIN_DIR/gitea-runner" \
        "$url/gitea-runner-$RUNNER_VERSION-linux-amd64"
    chmod +x "$BIN_DIR/gitea-runner"
fi

echo "==> Registering runner '$NAME' at $INSTANCE"
if [ ! -f "$CONFIG" ]; then
    "$BIN_DIR/gitea-runner" config init --config "$CONFIG"
fi
# Keep the credentials next to the config instead of the current directory.
"$BIN_DIR/gitea-runner" config set --config "$CONFIG" runner.file "$RUNNER_FILE"
(cd "$CONFIG_DIR" && "$BIN_DIR/gitea-runner" register \
    --no-interactive \
    --instance "$INSTANCE" \
    --token "$TOKEN" \
    --name "$NAME" \
    --labels "$LABELS" \
    --config "$CONFIG")
chmod 600 "$RUNNER_FILE" 2>/dev/null || true

cat > "$UNIT_DIR/gitea-runner.service" <<UNIT_EOF
[Unit]
Description=Gitea Actions runner ($NAME)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$HOME
ExecStart=$BIN_DIR/gitea-runner daemon --config $CONFIG
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
UNIT_EOF

if command -v loginctl >/dev/null 2>&1; then
    linger="$(loginctl show-user "$USER" -p Linger --value 2>/dev/null || true)"
    if [ "$linger" != "yes" ]; then
        echo "==> Enabling lingering so the runner starts without a login"
        loginctl enable-linger "$USER" || \
            echo "warning: could not enable linger; run the runner manually" >&2
    fi
fi

systemctl --user daemon-reload
systemctl --user enable --now gitea-runner.service

echo "==> Status"
systemctl --user --no-pager status gitea-runner.service || true
echo "Runner '$NAME' listens for labels: $LABELS"
