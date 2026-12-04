#!/usr/bin/env bash
# Installs cmux-bridge as a LaunchAgent so the Android app can reach cmux over Tailscale.
#
#   bridge/install.sh            install / update and (re)start
#   bridge/install.sh --print    print the setup link + QR again
#   bridge/install.sh --rotate   new bridge token (phones must re-pair)
#   bridge/install.sh --uninstall
#
# What it changes on this Mac:
#   ~/.config/cmux-bridge/token            bridge bearer token (0600)
#   ~/.local/state/cmux/socket-control-password  cmux's socket password (created if missing, 0600)
#   ~/.config/cmux/cmux.json               automation.socketControlMode = "password" (JSONC kept, backed up first)
#   ~/Library/LaunchAgents/io.github.danielferrarir.cmux-bridge.plist
set -euo pipefail

LABEL="io.github.danielferrarir.cmux-bridge"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="$HOME/.config/cmux-bridge"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CMUX_JSON="$HOME/.config/cmux/cmux.json"
PORT="${CMUX_BRIDGE_PORT:-7799}"
LOG_DIR="$HOME/Library/Logs/cmux-bridge"

die() { echo "error: $*" >&2; exit 1; }

find_cmux() {
  command -v cmux 2>/dev/null && return
  [ -x /Applications/cmux.app/Contents/Resources/bin/cmux ] && echo /Applications/cmux.app/Contents/Resources/bin/cmux && return
  return 1
}

find_tailscale() {
  command -v tailscale 2>/dev/null && return
  for p in /Applications/Tailscale.app/Contents/MacOS/Tailscale /opt/homebrew/bin/tailscale /usr/local/bin/tailscale; do
    [ -x "$p" ] && echo "$p" && return
  done
  return 1
}

find_node() {
  command -v node 2>/dev/null && return
  for p in /opt/homebrew/bin/node /usr/local/bin/node; do [ -x "$p" ] && echo "$p" && return; done
  ls -d "$HOME"/.nvm/versions/node/*/bin/node 2>/dev/null | sort -V | tail -1
}

gen_secret() { openssl rand -hex 24; }

print_setup() {
  local ts host dns
  ts="$(find_tailscale || true)"
  host=""
  if [ -n "$ts" ]; then
    dns="$("$ts" status --json 2>/dev/null | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null || true)"
    host="${dns:-$("$ts" ip -4 2>/dev/null | head -1)}"
  fi
  [ -n "$host" ] || host="<your-mac-tailscale-name>"
  local token link
  token="$(cat "$CONFIG_DIR/token")"
  link="cmux-bridge://$host:$PORT?token=$token"
  echo
  echo "  Bridge URL : http://$host:$PORT"
  echo "  Token      : $token"
  echo "  Setup link : $link"
  echo
  if command -v qrencode >/dev/null 2>&1; then
    qrencode -t ansiutf8 "$link"
    echo "  Scan this in the cmux Android app (Scan setup QR)."
  else
    echo "  (brew install qrencode to get a scannable QR code here)"
  fi
  echo
}

# cmux reads the socket password from this file (it watches it for changes).
CMUX_PASSWORD_FILE="$HOME/.local/state/cmux/socket-control-password"

ensure_socket_password() {
  if [ ! -s "$CMUX_PASSWORD_FILE" ]; then
    mkdir -p "$(dirname "$CMUX_PASSWORD_FILE")"
    ( umask 077; gen_secret > "$CMUX_PASSWORD_FILE" )
  fi
  chmod 600 "$CMUX_PASSWORD_FILE"
}

# Sets automation.socketControlMode = "password" in cmux.json, which is JSONC:
# comments are kept, nothing else is touched, and no password goes in the file.
set_socket_password_mode() {
  local cmux="$1"
  mkdir -p "$(dirname "$CMUX_JSON")"
  if [ -f "$CMUX_JSON" ]; then
    cp "$CMUX_JSON" "$CMUX_JSON.bak.$(date +%Y%m%d-%H%M%S)"
  else
    echo '{}' > "$CMUX_JSON"
  fi
  /usr/bin/python3 - "$CMUX_JSON" <<'PY'
import json, re, sys
path = sys.argv[1]
src = open(path).read()

def strip_jsonc(t):
    out, i, n, in_str = [], 0, len(t), False
    while i < n:
        c = t[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n: out.append(t[i + 1]); i += 2; continue
            if c == '"': in_str = False
            i += 1; continue
        if c == '"': in_str = True; out.append(c); i += 1; continue
        if t.startswith("//", i):
            j = t.find("\n", i); i = n if j < 0 else j; continue
        if t.startswith("/*", i):
            j = t.find("*/", i + 2); i = n if j < 0 else j + 2; continue
        out.append(c); i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))

try:
    data = json.loads(strip_jsonc(src) or "{}")
except json.JSONDecodeError as e:
    sys.exit(f"could not parse {path} ({e}); set automation.socketControlMode to \"password\" by hand")
auto = data.get("automation")
if isinstance(auto, dict) and auto.get("socketControlMode") == "password":
    sys.exit(0)
lines = src.split("\n")
live = lambda l: not l.lstrip().startswith("//")
if auto is None:
    k = next(i for i, l in enumerate(lines) if live(l) and "{" in l)
    lines.insert(k + 1, '  "automation": { "socketControlMode": "password" },')
else:
    k = next((i for i, l in enumerate(lines) if live(l) and re.search(r'"socketControlMode"\s*:', l)), None)
    if k is not None:
        lines[k] = re.sub(r'("socketControlMode"\s*:\s*)"[^"]*"', r'\1"password"', lines[k])
    else:
        k = next(i for i, l in enumerate(lines) if live(l) and re.search(r'"automation"\s*:\s*\{', l))
        lines[k] = re.sub(r'("automation"\s*:\s*\{)', r'\1 "socketControlMode": "password",', lines[k], count=1)
out = "\n".join(lines)
d = json.loads(strip_jsonc(out))
assert d["automation"]["socketControlMode"] == "password", "edit failed"
open(path, "w").write(out)
PY
  "$cmux" reload-config >/dev/null 2>&1 || true
}

uninstall() {
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
  echo "Removed the LaunchAgent. Kept $CONFIG_DIR."
  echo "To restore cmux's default socket access, set automation.socketControlMode back to \"cmuxOnly\""
  echo "in $CMUX_JSON (backups: $CMUX_JSON.bak.*) and run: cmux reload-config"
}

case "${1:-}" in
  --uninstall) uninstall; exit 0 ;;
  --print) [ -f "$CONFIG_DIR/token" ] || die "not installed"; print_setup; exit 0 ;;
  --rotate) mkdir -p "$CONFIG_DIR"; gen_secret > "$CONFIG_DIR/token"; chmod 600 "$CONFIG_DIR/token"
            launchctl kickstart -k "gui/$(id -u)/$LABEL" 2>/dev/null || true; print_setup; exit 0 ;;
  "") ;;
  *) die "unknown option $1" ;;
esac

CMUX="$(find_cmux)" || die "cmux CLI not found (is cmux installed?)"
NODE="$(find_node)" || die "node not found (install Node 18+)"
[ -n "$NODE" ] || die "node not found (install Node 18+)"
find_tailscale >/dev/null || echo "warning: tailscale CLI not found; the bridge will look for a 100.x address itself"

mkdir -p "$CONFIG_DIR" "$LOG_DIR"
chmod 700 "$CONFIG_DIR"
[ -s "$CONFIG_DIR/token" ] || gen_secret > "$CONFIG_DIR/token"
chmod 600 "$CONFIG_DIR/token"
ensure_socket_password

echo "Switching cmux socket access to password mode (backup of cmux.json is kept)…"
set_socket_password_mode "$CMUX"

mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$NODE</string>
    <string>$HERE/cmux-bridge.mjs</string>
    <string>--port</string><string>$PORT</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin:/Applications/Tailscale.app/Contents/MacOS</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG_DIR/bridge.log</string>
  <key>StandardErrorPath</key><string>$LOG_DIR/bridge.log</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 2
echo "cmux-bridge is running (logs: $LOG_DIR/bridge.log)."
tail -n 3 "$LOG_DIR/bridge.log" 2>/dev/null || true
print_setup
