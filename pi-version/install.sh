#!/usr/bin/env bash
# =============================================================================
#  tryggt-natverk: Tailscale + Pi-hole, set up in one go
#  https://github.com/labilone/Safe_network
#  For Raspberry Pi OS, Debian and Ubuntu.
#
#  Usage:
#    sudo ./install.sh                # asks for anything that is missing
#    sudo ./install.sh config.env     # reads settings from a file
# =============================================================================
set -euo pipefail

# ---------- Output helpers ----------------------------------------------------
grn() { printf '\033[1;32m%s\033[0m\n' "$*"; }
ylw() { printf '\033[1;33m%s\033[0m\n' "$*"; }
red() { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
step() { echo; grn "==> $*"; }
die() { red "ERROR: $*"; exit 1; }

# ---------- Pre-flight checks -------------------------------------------------
[[ $EUID -eq 0 ]] || die "Run the script with sudo:  sudo $0"
command -v apt-get >/dev/null || die "This script needs Debian, Ubuntu or Raspberry Pi OS (apt)."

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${1:-$SCRIPT_DIR/config.env}"
if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck source=/dev/null
  source "$CONFIG_FILE"
  grn "Loaded settings from $CONFIG_FILE"
fi

# ---------- Ask for anything missing ------------------------------------------
ask() {          # ask VAR "Question" [default]
  local var=$1 text=$2 def=${3:-}
  if [[ -z "${!var:-}" ]]; then
    local answer
    read -rp "$text${def:+ [$def]}: " answer
    printf -v "$var" '%s' "${answer:-$def}"
  fi
}
ask_secret() {   # ask_secret VAR "Question" (empty answer allowed)
  local var=$1 text=$2
  if [[ -z "${!var:-}" ]]; then
    local answer
    read -rsp "$text: " answer; echo
    printf -v "$var" '%s' "$answer"
  fi
}
is_yes() { [[ "${1,,}" =~ ^(y|yes|j|ja)$ ]]; }

echo
grn "tryggt-natverk – Tailscale + Pi-hole"
echo "Create your keys at https://login.tailscale.com/admin/settings/keys"
echo

ask_secret TS_AUTHKEY       "Tailscale auth key (tskey-auth-...)"
[[ -n "$TS_AUTHKEY" ]] || die "An auth key is required."
ask_secret TS_API_KEY       "Tailscale API access token (tskey-api-..., empty = set DNS manually)"
ask        TS_HOSTNAME      "Device name in Tailscale" "pihole"
ask        EXIT_NODE        "Make this device an exit node? (yes/no)" "no"
ask        PIHOLE_UPSTREAMS "Upstream DNS (comma separated)" "9.9.9.9,149.112.112.112"
if [[ -n "$TS_API_KEY" && -z "${FALLBACK_DNS+x}" ]]; then
  echo "A fallback DNS keeps the internet working if the Pi-hole is down,"
  echo "but some queries may then bypass the blocking."
  ask FALLBACK_DNS "Fallback DNS (empty = none)" ""
fi
ask_secret PIHOLE_PASSWORD  "Password for the Pi-hole web interface"
[[ -n "$PIHOLE_PASSWORD" ]] || die "A Pi-hole password is required."

# ---------- 1. Base packages --------------------------------------------------
step "Installing base packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates >/dev/null

# ---------- 2. Free port 53 (Ubuntu runs systemd-resolved) --------------------
if systemctl is-active --quiet systemd-resolved; then
  step "Disabling the systemd-resolved stub listener on port 53"
  mkdir -p /etc/systemd/resolved.conf.d
  printf '[Resolve]\nDNSStubListener=no\n' > /etc/systemd/resolved.conf.d/pihole.conf
  ln -sf /run/systemd/resolve/resolv.conf /etc/resolv.conf
  systemctl restart systemd-resolved
fi

# ---------- 3. Tailscale ------------------------------------------------------
step "Installing Tailscale"
if ! command -v tailscale >/dev/null; then
  curl -fsSL https://tailscale.com/install.sh | sh
else
  echo "Tailscale is already installed."
fi

TS_ARGS=(--authkey="$TS_AUTHKEY" --hostname="$TS_HOSTNAME" --accept-dns=false)
if is_yes "$EXIT_NODE"; then
  step "Enabling IP forwarding for the exit node"
  cat > /etc/sysctl.d/99-tailscale.conf <<'EOF'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
  sysctl -p /etc/sysctl.d/99-tailscale.conf >/dev/null
  TS_ARGS+=(--advertise-exit-node)
fi

step "Connecting to Tailscale"
tailscale up "${TS_ARGS[@]}"
TS_IP="$(tailscale ip -4 | head -n1)"
[[ -n "$TS_IP" ]] || die "Did not get a Tailscale IP."
echo "Tailscale IP: $TS_IP"

# ---------- 4. Pi-hole --------------------------------------------------------
step "Installing Pi-hole (unattended)"
if ! command -v pihole >/dev/null; then
  # Pi-hole only skips its setup dialogs if a config file already exists
  if [[ ! -f /etc/pihole/pihole.toml ]]; then
    NIC="$(ip route get 1.1.1.1 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n1)"
    mkdir -p /etc/pihole
    cat > /etc/pihole/pihole.toml <<EOF
[dns]
  upstreams = ["9.9.9.9", "149.112.112.112"]
  interface = "${NIC:-eth0}"
  listeningMode = "ALL"
  queryLogging = true

[misc]
  privacylevel = 0
EOF
  fi
  curl -sSL https://install.pi-hole.net | bash /dev/stdin --unattended
else
  echo "Pi-hole is already installed."
fi

step "Configuring Pi-hole"
# Turn "a,b,c" into the JSON list ["a","b","c"]
UPSTREAMS_JSON="[\"${PIHOLE_UPSTREAMS//,/\",\"}\"]"
UPSTREAMS_JSON="${UPSTREAMS_JSON// /}"
pihole-FTL --config dns.upstreams "$UPSTREAMS_JSON" >/dev/null
# ALL is needed to answer Tailscale clients (100.x.y.z is not a "local" network)
pihole-FTL --config dns.listeningMode ALL >/dev/null
pihole setpassword "$PIHOLE_PASSWORD" >/dev/null
systemctl restart pihole-FTL

step "Adding protection blocklists (ads, tracking, scams, malware)"
# HaGeZi Pro: ads, tracking, fake shops, pop-up ads
# HaGeZi TIF: malware, phishing, scareware and other known threats
: "${BLOCKLISTS:=https://hagezi-mirror.dnsbunker.org/adblock/pro.txt https://hagezi-mirror.dnsbunker.org/adblock/tif.txt}"
for url in $BLOCKLISTS; do
  pihole-FTL sqlite3 /etc/pihole/gravity.db \
    "INSERT OR IGNORE INTO adlist (address, enabled, comment) VALUES ('$url', 1, 'tryggt-natverk');" \
    && echo "  + $url"
done
echo "Downloading the lists (this can take a few minutes)..."
pihole -g >/dev/null || ylw "Could not update the blocklists now; Pi-hole will retry automatically."

# ---------- 5. Point the whole tailnet at Pi-hole -----------------------------
DNS_DONE=no
EXPIRY_DONE=no
if [[ -n "${TS_API_KEY:-}" ]]; then
  api() { curl -fsS -u "$TS_API_KEY:" -H 'Content-Type: application/json' \
            -X POST "https://api.tailscale.com/api/v2/$1" -d "$2" >/dev/null; }

  step "Setting Pi-hole as DNS for your whole tailnet"
  DNS_LIST="\"$TS_IP\""
  [[ -n "${FALLBACK_DNS:-}" ]] && DNS_LIST+=",\"$FALLBACK_DNS\""
  if api tailnet/-/dns/nameservers "{\"dns\":[$DNS_LIST]}" \
     && api tailnet/-/dns/preferences '{"magicDNS":true}'; then
    DNS_DONE=yes
  else
    ylw "The API call failed. Do the DNS step manually (see below)."
  fi

  step "Disabling key expiry for this device"
  NODE_ID="$(tailscale status --json | grep -m1 -o '"ID": *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' || true)"
  if [[ -n "$NODE_ID" ]] && api "device/$NODE_ID/key" '{"keyExpiryDisabled":true}'; then
    EXPIRY_DONE=yes
  else
    ylw "Could not disable key expiry automatically (see below)."
  fi
fi

# ---------- Done --------------------------------------------------------------
echo
grn "============================================================"
grn " Done!"
grn "============================================================"
echo " Pi-hole web interface:  http://$TS_IP/admin"
echo " SSH over Tailscale:     ssh ${SUDO_USER:-$USER}@$TS_IP"
echo
ylw " Left to do in the Tailscale admin console:"
echo "  https://login.tailscale.com/admin/dns"
if [[ $DNS_DONE == no ]]; then
  echo "   • Global nameservers → Add nameserver → Custom → $TS_IP"
fi
echo "   • Turn on 'Override DNS servers'"
if [[ " ${TS_ARGS[*]} " == *advertise-exit-node* || $EXPIRY_DONE == no ]]; then
  echo "  https://login.tailscale.com/admin/machines"
fi
if [[ " ${TS_ARGS[*]} " == *advertise-exit-node* ]]; then
  echo "   • '$TS_HOSTNAME' → ⋯ menu → Edit route settings → approve 'Use as exit node'"
fi
if [[ $EXPIRY_DONE == no ]]; then
  echo "   • '$TS_HOSTNAME' → ⋯ menu → Disable key expiry"
fi
echo
ylw " Security: delete config.env if it contains your keys."
