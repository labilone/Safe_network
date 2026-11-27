#!/usr/bin/env bash
# =============================================================================
#  tryggt-natverk (Docker): Tailscale + Pi-hole, set up in one go
#  https://github.com/labilone/Safe_network
#  Usage:  ./setup.sh
# =============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

grn() { printf '\033[1;32m%s\033[0m\n' "$*"; }
ylw() { printf '\033[1;33m%s\033[0m\n' "$*"; }
die() { printf '\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

command -v docker >/dev/null || die "Docker is missing. Install it: https://docs.docker.com/engine/install/"
docker compose version >/dev/null 2>&1 || die "Docker Compose (v2) is missing."
[[ -e /dev/net/tun ]] || die "/dev/net/tun is missing on the host."

# ---------- Create .env if missing --------------------------------------------
if [[ ! -f .env ]]; then
  grn "tryggt-natverk – first-time setup"
  echo "Create your keys at https://login.tailscale.com/admin/settings/keys"
  read -rsp "Tailscale auth key (tskey-auth-...): " TS_AUTHKEY; echo
  [[ -n "$TS_AUTHKEY" ]] || die "An auth key is required."
  read -rsp "Tailscale API access token (empty = set DNS manually): " TS_API_KEY; echo
  read -rp  "Device name in Tailscale [pihole]: " TS_HOSTNAME
  read -rp  "Exit node? (yes/no) [no]: " EXIT
  FALLBACK_DNS=""
  if [[ -n "$TS_API_KEY" ]]; then
    echo "A fallback DNS keeps the internet working if the Pi-hole is down,"
    echo "but some queries may then bypass the blocking."
    read -rp "Fallback DNS (empty = none): " FALLBACK_DNS
  fi
  read -rsp "Pi-hole password: " PIHOLE_PASSWORD; echo
  [[ -n "$PIHOLE_PASSWORD" ]] || die "A password is required."
  [[ "${EXIT:-no}" =~ ^(y|yes|j|ja)$ ]] && EXTRA="--advertise-exit-node" || EXTRA=""
  HOST_TZ="$(cat /etc/timezone 2>/dev/null || timedatectl show -p Timezone --value 2>/dev/null || echo UTC)"
  umask 077
  cat > .env <<EOF
TS_AUTHKEY=$TS_AUTHKEY
TS_API_KEY=$TS_API_KEY
TS_HOSTNAME=${TS_HOSTNAME:-pihole}
TS_EXTRA_ARGS=$EXTRA
FALLBACK_DNS=$FALLBACK_DNS
PIHOLE_PASSWORD=$PIHOLE_PASSWORD
PIHOLE_UPSTREAMS=9.9.9.9;149.112.112.112
TZ=$HOST_TZ
EOF
  grn "Saved .env (readable only by you)."
fi

set -a; source .env; set +a

# ---------- Start -------------------------------------------------------------
grn "==> Starting the containers"
docker compose up -d

grn "==> Waiting for a Tailscale IP"
TS_IP=""
for _ in $(seq 1 30); do
  TS_IP="$(docker compose exec -T tailscale tailscale ip -4 2>/dev/null | head -n1 || true)"
  [[ -n "$TS_IP" ]] && break
  sleep 2
done
[[ -n "$TS_IP" ]] || die "No Tailscale IP after 60 s. Check: docker compose logs tailscale"
echo "Tailscale IP: $TS_IP"

# ---------- Blocklists --------------------------------------------------------
grn "==> Adding protection blocklists (ads, tracking, scams, malware)"
# HaGeZi Pro: ads, tracking, fake shops, pop-up ads
# HaGeZi TIF: malware, phishing, scareware and other known threats
: "${BLOCKLISTS:=https://hagezi-mirror.dnsbunker.org/adblock/pro.txt https://hagezi-mirror.dnsbunker.org/adblock/tif.txt}"
for _ in $(seq 1 30); do
  docker compose exec -T pihole test -f /etc/pihole/gravity.db 2>/dev/null && break
  sleep 2
done
for url in $BLOCKLISTS; do
  docker compose exec -T pihole pihole-FTL sqlite3 /etc/pihole/gravity.db \
    "INSERT OR IGNORE INTO adlist (address, enabled, comment) VALUES ('$url', 1, 'tryggt-natverk');" \
    && echo "  + $url"
done
echo "Downloading the lists (this can take a few minutes)..."
docker compose exec -T pihole pihole -g >/dev/null \
  || ylw "Could not update the blocklists now; Pi-hole will retry automatically."

# ---------- DNS for the whole tailnet -----------------------------------------
DNS_DONE=no
EXPIRY_DONE=no
if [[ -n "${TS_API_KEY:-}" ]]; then
  api() { curl -fsS -u "$TS_API_KEY:" -H 'Content-Type: application/json' \
            -X POST "https://api.tailscale.com/api/v2/$1" -d "$2" >/dev/null; }

  grn "==> Setting Pi-hole as DNS for your whole tailnet"
  DNS_LIST="\"$TS_IP\""
  [[ -n "${FALLBACK_DNS:-}" ]] && DNS_LIST+=",\"$FALLBACK_DNS\""
  if api tailnet/-/dns/nameservers "{\"dns\":[$DNS_LIST]}" \
     && api tailnet/-/dns/preferences '{"magicDNS":true}'; then
    DNS_DONE=yes
  else
    ylw "The API call failed. Do the DNS step manually (see below)."
  fi

  grn "==> Disabling key expiry for this device"
  NODE_ID="$(docker compose exec -T tailscale tailscale status --json 2>/dev/null \
             | grep -m1 -o '"ID": *"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/' || true)"
  if [[ -n "$NODE_ID" ]] && api "device/$NODE_ID/key" '{"keyExpiryDisabled":true}'; then
    EXPIRY_DONE=yes
  else
    ylw "Could not disable key expiry automatically (see below)."
  fi
fi

# ---------- Done --------------------------------------------------------------
echo
grn "============================================================"
grn " Done!  Pi-hole: http://$TS_IP/admin"
grn "============================================================"
ylw " Left to do at https://login.tailscale.com/admin/dns"
[[ $DNS_DONE == no ]] && echo "   • Global nameservers → Add nameserver → Custom → $TS_IP"
echo "   • Turn on 'Override DNS servers'"
if [[ "${TS_EXTRA_ARGS:-}" == *advertise-exit-node* || $EXPIRY_DONE == no ]]; then
  echo " And at https://login.tailscale.com/admin/machines"
fi
if [[ "${TS_EXTRA_ARGS:-}" == *advertise-exit-node* ]]; then
  echo "   • '${TS_HOSTNAME:-pihole}' → ⋯ menu → Edit route settings → approve 'Use as exit node'"
fi
if [[ $EXPIRY_DONE == no ]]; then
  echo "   • '${TS_HOSTNAME:-pihole}' → ⋯ menu → Disable key expiry"
fi
