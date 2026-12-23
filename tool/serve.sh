#!/usr/bin/env bash
# Offers dist/ to phones on the same Wi-Fi. Leave it running while the phone
# updates; Ctrl+C stops it. Nothing outside dist/ is shared.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f dist/update.json ] || { echo "Run tool/release.sh first." >&2; exit 1; }
port=${1:-8080}
ip=$(ip -4 route get 192.0.2.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')
echo "In Phase: Service, Updates, Set address:  ${ip:-<address of this computer>}:$port"
exec python3 -I -m http.server "$port" --directory dist
