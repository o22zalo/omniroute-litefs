#!/usr/bin/env bash
set -euo pipefail

# Resolve a reachable Consul HTTP endpoint from the current shell context.
# Prefer direct IP endpoints (127.0.0.1 / container IP) over DNS to avoid flaky
# name resolution on CI runners.
# Priority:
# 1) CONSUL_HTTP_ADDR if healthy
# 2) CONSUL_HTTP_ADDR host resolved to IP (if possible)
# 3) local endpoints (127.0.0.1 / localhost / container IP)

normalize_url() {
  local raw="$1"
  if [[ "$raw" =~ ^https?:// ]]; then
    echo "$raw"
  elif [[ "$raw" == *:* ]]; then
    echo "http://$raw"
  else
    echo "http://$raw:8500"
  fi
}

is_consul_healthy() {
  local base="$1"
  local leader
  leader="$(curl -fsS --max-time 3 "$base/v1/status/leader" 2>/dev/null || true)"
  # consul returns quoted address string when healthy, empty string when no leader
  if [ -n "$leader" ] && [ "$leader" != '""' ]; then
    return 0
  fi
  return 1
}

extract_host_port() {
  local url="$1"
  local no_scheme="${url#http://}"
  no_scheme="${no_scheme#https://}"
  local host_port="${no_scheme%%/*}"
  local host="${host_port%%:*}"
  local port="${host_port#*:}"
  if [ "$port" = "$host_port" ]; then
    port="8500"
  fi
  echo "$host" "$port"
}

resolve_to_ip_url() {
  local url="$1"
  local host port ip
  read -r host port < <(extract_host_port "$url")

  if [[ "$host" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "$url"
    return 0
  fi

  if command -v getent >/dev/null 2>&1; then
    ip="$(getent ahostsv4 "$host" 2>/dev/null | awk '{print $1; exit}')"
    if [ -n "$ip" ]; then
      echo "http://${ip}:${port}"
      return 0
    fi
  fi

  if command -v docker >/dev/null 2>&1; then
    ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$host" 2>/dev/null || true)"
    if [ -n "$ip" ]; then
      echo "http://${ip}:${port}"
      return 0
    fi
  fi

  return 1
}

wait_for_healthy() {
  local url="$1"
  local attempts="${2:-20}"
  local sleep_sec="${3:-2}"

  for _ in $(seq 1 "$attempts"); do
    if is_consul_healthy "$url"; then
      echo "$url"
      return 0
    fi
    sleep "$sleep_sec"
  done

  return 1
}

candidates=()

if [ -n "${CONSUL_HTTP_ADDR:-}" ]; then
  C_URL="$(normalize_url "$CONSUL_HTTP_ADDR")"
  candidates+=("$C_URL")
  if C_IP_URL="$(resolve_to_ip_url "$C_URL" 2>/dev/null)"; then
    candidates+=("$C_IP_URL")
  fi
fi

candidates+=("http://127.0.0.1:8500" "http://localhost:8500")

if command -v docker >/dev/null 2>&1; then
  CONSUL_CONTAINER_IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' consul 2>/dev/null || true)"
  if [ -n "$CONSUL_CONTAINER_IP" ]; then
    candidates+=("http://${CONSUL_CONTAINER_IP}:8500")
  fi
fi

for candidate in "${candidates[@]}"; do
  if resolved="$(wait_for_healthy "$candidate" 15 2 2>/dev/null)"; then
    echo "$resolved"
    exit 0
  fi
done

echo "Unable to resolve healthy CONSUL_HTTP_ADDR. Ensure Consul is running and reachable by IP (e.g. 127.0.0.1:8500)." >&2
exit 1
