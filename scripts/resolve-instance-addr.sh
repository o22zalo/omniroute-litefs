#!/usr/bin/env bash
set -euo pipefail

# Resolve a stable advertise address for LiteFS lease/proxy discovery.
# Priority:
# 1) INSTANCE_ADDR (explicit override)
# 2) TS_IP / TAILSCALE_IP (explicit IP override)
# 3) tailscale ip -4 (preferred: direct IP, avoids DNS flakiness)
# 4) tailscale status --json .Self.TailscaleIPs[0] (IPv4)
# 5) TS_DNS_NAME (explicit tailscale magicdns name)
# 6) TS_NODE_NAME + TAILSCALE_TAILNET -> <node>.<tailnet>
# 7) tailscale status --json .Self.DNSName

if [ -n "${INSTANCE_ADDR:-}" ]; then
  echo "$INSTANCE_ADDR"
  exit 0
fi

if [ -n "${TS_IP:-}" ]; then
  echo "$TS_IP"
  exit 0
fi

if [ -n "${TAILSCALE_IP:-}" ]; then
  echo "$TAILSCALE_IP"
  exit 0
fi

if command -v tailscale >/dev/null 2>&1; then
  TS_IPV4="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
  if [ -n "$TS_IPV4" ]; then
    echo "$TS_IPV4"
    exit 0
  fi

  STATUS_JSON="$(tailscale status --json 2>/dev/null || true)"
  if [ -n "$STATUS_JSON" ]; then
    TS_IPV4="$(printf '%s' "$STATUS_JSON" | sed -n 's/.*"TailscaleIPs"[[:space:]]*:[[:space:]]*\[[[:space:]]*"\([0-9.]*\)".*/\1/p' | head -n1)"
    if [ -n "$TS_IPV4" ]; then
      echo "$TS_IPV4"
      exit 0
    fi
  fi
fi

if [ -n "${TS_DNS_NAME:-}" ]; then
  echo "$TS_DNS_NAME"
  exit 0
fi

if [ -n "${TS_NODE_NAME:-}" ] && [ -n "${TAILSCALE_TAILNET:-}" ]; then
  echo "${TS_NODE_NAME}.${TAILSCALE_TAILNET}"
  exit 0
fi

if command -v tailscale >/dev/null 2>&1; then
  DNS_NAME="$(tailscale status --json 2>/dev/null | sed -n 's/.*"DNSName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  if [ -n "$DNS_NAME" ]; then
    # tailscale status often returns trailing dot.
    echo "${DNS_NAME%.}"
    exit 0
  fi
fi

echo "Unable to resolve INSTANCE_ADDR. Set INSTANCE_ADDR/TS_IP/TAILSCALE_IP, or ensure tailscale is connected." >&2
exit 1
