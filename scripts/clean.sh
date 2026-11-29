#!/usr/bin/env bash
# Frees disk space by deleting generated build output in the Ohara repo (macOS, Linux, Git Bash).
# Only a fixed list of generated folders is removed; source and git history are never touched.
#
#   scripts/clean.sh            Android/Gradle build output, .cxx native builds, Expo caches, test caches
#   scripts/clean.sh --deep     also mobile/node_modules (reinstall: cd mobile && npm install)
#   scripts/clean.sh --gradle   also ~/.gradle/caches (shared by all your Gradle projects)
#   scripts/clean.sh --dry-run  show what would go, delete nothing
set -euo pipefail

DEEP=0; GRADLE=0; DRY=0
for arg in "$@"; do
  case "$arg" in
    --deep) DEEP=1 ;; --gradle) GRADLE=1 ;; --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -d "$ROOT/openspec" && -f "$ROOT/mobile/package.json" ]] || { echo "Not the Ohara repo root: $ROOT" >&2; exit 1; }
cd "$ROOT"

targets=(
  mobile/android/build mobile/android/app/build mobile/android/app/.cxx mobile/android/.gradle mobile/android/.kotlin
  mobile/.expo mobile/dist mobile/web-build mobile/.metro-cache mobile/tsconfig.tsbuildinfo
  .pytest_cache backend/.pytest_cache backend/.ruff_cache backend/.mypy_cache
)
(( DEEP )) && targets+=(mobile/node_modules)
if [[ -d backend ]]; then
  while IFS= read -r -d '' d; do targets+=("${d#./}"); done < <(find backend -type d -name __pycache__ -print0)
fi
if (( ! DEEP )) && [[ -d mobile/node_modules ]]; then
  while IFS= read -r -d '' d; do targets+=("${d#./}"); done < <(
    find mobile/node_modules -maxdepth 6 -type d \( -path '*/android/build' -o -path '*/android/.cxx' -o -path '*/android/app/build' -o -path '*/android/app/.cxx' \) -print0)
fi
extra=()
(( GRADLE )) && [[ -d "$HOME/.gradle/caches" ]] && extra+=("$HOME/.gradle/caches")

if (( ! DRY )) && [[ -x mobile/android/gradlew ]]; then
  echo "Stopping Gradle daemons..."; (cd mobile/android && ./gradlew --stop >/dev/null 2>&1 || true)
fi

bytes() { du -sk "$1" 2>/dev/null | awk '{print $1*1024}'; }
human() { awk -v b="$1" 'BEGIN{ if(b>=1073741824) printf "%.2f GB",b/1073741824; else if(b>=1048576) printf "%.1f MB",b/1048576; else printf "%.0f KB",b/1024 }'; }

total=0
for rel in $(printf '%s\n' "${targets[@]}" "${extra[@]}" | sort -u); do
  [[ -e "$rel" ]] || continue
  size=$(bytes "$rel"); total=$((total + size))
  if (( DRY )); then printf '%-60s %10s  would delete\n' "$rel" "$(human "$size")"
  else rm -rf -- "$rel"; printf '%-60s %10s  deleted\n' "$rel" "$(human "$size")"; fi
done
(( DRY )) && echo "Would free: $(human $total). Dry run only." || echo "Freed: $(human $total)"
(( DEEP && ! DRY )) && echo "Reinstall dependencies with: cd mobile && npm install" || true
