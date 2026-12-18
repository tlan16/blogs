#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v docker >/dev/null 2>&1; then
  echo "error: docker not found in PATH" >&2
  exit 1
fi

open_browser=false
extra_args=()

while (($# > 0)); do
  case "$1" in
    -o|--open) open_browser=true ;;
    -h|--help)
      echo "Usage: $0 [-o|--open] [zola serve args...]"
      exit 0
      ;;
    *) extra_args+=("$1") ;;
  esac
  shift
done

open_url() {
  local url="$1"
  if command -v open >/dev/null 2>&1; then
    open "$url"
  elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$url" >/dev/null 2>&1 &
  elif command -v wslview >/dev/null 2>&1; then
    wslview "$url"
  else
    echo "warning: no browser opener found; visit $url" >&2
  fi
}

if [[ "$open_browser" == true ]]; then
  (
    for _ in $(seq 1 60); do
      if curl -fsS http://localhost:1111 >/dev/null 2>&1; then
        open_url "http://localhost:1111"
        exit 0
      fi
      sleep 0.5
    done
  ) &
fi

cmd=(serve --interface 0.0.0.0 --port 1111 --base-url localhost)
if ((${#extra_args[@]} > 0)); then
  cmd+=("${extra_args[@]}")
fi

exec docker compose run --rm --service-ports preview "${cmd[@]}"
