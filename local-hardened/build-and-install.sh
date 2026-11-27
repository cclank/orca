#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "$REPO_ROOT"

INSTALL_APP=0
SKIP_INSTALL_DEPS=0

for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_APP=1
      ;;
    --skip-install-deps)
      SKIP_INSTALL_DEPS=1
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./local-hardened/build-and-install.sh [--install] [--skip-install-deps]

Options:
  --install            Backup current /Applications/Orca.app & user data, swap in new build, and launch
  --skip-install-deps  Skip pnpm install steps (use when node_modules is already up to date)

Environment:
  ORCA_NODE24_BIN      Optional directory containing Node 24 (+ pnpm/corepack) if default node is not v24.x
  ORCA_BACKUP_DIR      Backup directory for --install (default: $HOME/orca-backups)
EOF
      exit 0
      ;;
    *)
      echo "[build] Unknown argument: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ -n "${ORCA_NODE24_BIN:-}" ]]; then
  export PATH="${ORCA_NODE24_BIN}:$PATH"
fi

NODE_VER="$(node -v 2>/dev/null || true)"
if [[ ! "$NODE_VER" =~ ^v24\. ]]; then
  echo "[build] Error: Orca requires Node 24.x (found '${NODE_VER:-none}')." >&2
  echo "Hint: set ORCA_NODE24_BIN=/path/to/node24/bin before running this script." >&2
  exit 1
fi

PNPM_VER="$(pnpm --version 2>/dev/null || true)"
if [[ -z "$PNPM_VER" ]]; then
  echo "[build] Error: pnpm is not available on PATH." >&2
  exit 1
fi
echo "[build] Using node ${NODE_VER}, pnpm ${PNPM_VER}"

export ORCA_BACKGROUND_LAUNCH=1
export ORCA_COMPUTER_MACOS_SIGN_IDENTITY=-
export CSC_IDENTITY_AUTO_DISCOVERY=false

if [[ "$SKIP_INSTALL_DEPS" -eq 0 ]]; then
  echo "[build] Installing root and mobile dependencies..."
  pnpm install --frozen-lockfile
  pnpm --dir mobile install --frozen-lockfile --ignore-scripts
  pnpm --dir mobile run postinstall
fi

echo "[build] Compiling desktop assets and macOS native helpers..."
pnpm run build:desktop
pnpm run build:native
pnpm run ensure:electron-runtime

echo "[build] Packaging arm64 Orca.app with empty-entitlement ad-hoc signature..."
node local-hardened/package-mac-local.mjs

APP_OUT="$REPO_ROOT/dist/mac-arm64/Orca.app"
echo "[build] Built bundle: $APP_OUT"
codesign --verify --deep --strict "$APP_OUT"
echo "[build] Version: $(defaults read "$APP_OUT/Contents/Info.plist" CFBundleShortVersionString)"

if [[ "$INSTALL_APP" -eq 0 ]]; then
  echo "[build] Build finished. Re-run with --install to backup and replace /Applications/Orca.app."
  exit 0
fi

BACKUP_ROOT="${ORCA_BACKUP_DIR:-$HOME/orca-backups}"
STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p "$BACKUP_ROOT"

if pgrep -f '/Applications/Orca.app/' >/dev/null 2>&1; then
  echo "[install] Quitting running /Applications/Orca.app..."
  osascript -e 'tell application "Orca" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 15); do
    if ! pgrep -f '/Applications/Orca.app/' >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
  if pgrep -f '/Applications/Orca.app/' >/dev/null 2>&1; then
    pkill -TERM -f '/Applications/Orca.app/' || true
    for _ in $(seq 1 10); do
      if ! pgrep -f '/Applications/Orca.app/' >/dev/null 2>&1; then
        break
      fi
      sleep 1
    done
  fi
  if pgrep -f '/Applications/Orca.app/' >/dev/null 2>&1; then
    echo "[install] Error: Orca processes are still running. Close Orca manually and retry." >&2
    exit 1
  fi
fi

if [[ -d /Applications/Orca.app ]]; then
  APP_BACKUP="$BACKUP_ROOT/Orca-backup-${STAMP}.app"
  echo "[install] Backing up /Applications/Orca.app -> $APP_BACKUP"
  ditto /Applications/Orca.app "$APP_BACKUP"
fi

USER_DATA_DIR="$HOME/Library/Application Support/orca"
if [[ -d "$USER_DATA_DIR" ]]; then
  DATA_BACKUP="$BACKUP_ROOT/orca-userdata-${STAMP}.tar.gz"
  echo "[install] Backing up user data -> $DATA_BACKUP"
  tar -czf "$DATA_BACKUP" \
    -C "$HOME/Library/Application Support" \
    --exclude='orca/*.sock' \
    --exclude='orca/Singleton*' \
    --exclude='orca/Cache' \
    --exclude='orca/Code Cache' \
    --exclude='orca/GPUCache' \
    --exclude='orca/DawnGraphiteCache' \
    --exclude='orca/DawnWebGPUCache' \
    --exclude='orca/daemon/*.sock' \
    orca
fi

echo "[install] Installing new Orca.app atomically..."
rm -rf /Applications/Orca.app.new
ditto "$APP_OUT" /Applications/Orca.app.new
codesign --verify --deep --strict /Applications/Orca.app.new
rm -rf /Applications/Orca.app
mv /Applications/Orca.app.new /Applications/Orca.app

echo "[install] Verifying installed app..."
codesign --verify --deep --strict /Applications/Orca.app
defaults read /Applications/Orca.app/Contents/Info.plist CFBundleShortVersionString
open -a /Applications/Orca.app
echo "[install] Installed and launched Orca cleanly."
