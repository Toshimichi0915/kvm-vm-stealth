#!/bin/bash
set -euo pipefail
S="$(cd "$(dirname "$0")" && pwd)"
sed "s|@SCRIPT@|$S/postboot.sh|" "$S/stealth-autotest.service.in" | sudo install -Dm644 /dev/stdin /etc/systemd/system/stealth-autotest.service
sudo systemctl daemon-reload
sudo systemctl enable stealth-autotest.service
echo "installed stealth-autotest.service (runs $S/postboot.sh at boot; log: /var/log/stealth-autotest.log)"
