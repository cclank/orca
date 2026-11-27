#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "$REPO_ROOT"

TARGET_REF="${1:-main}"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "[sync-upstream] Error: working tree is dirty. Commit or stash your changes first." >&2
  exit 1
fi

echo "[sync-upstream] Fetching upstream main and tags..."
git fetch --filter=blob:none upstream main --tags

echo "[sync-upstream] Updating local main -> upstream/main..."
git checkout main
git merge --ff-only upstream/main

if git remote get-url origin >/dev/null 2>&1; then
  echo "[sync-upstream] Pushing main to origin..."
  git push origin main
fi

if ! git show-ref --verify --quiet "refs/heads/custom/hardened"; then
  echo "[sync-upstream] Error: branch custom/hardened does not exist." >&2
  exit 1
fi

OLD_BASE="$(git merge-base custom/hardened "$TARGET_REF" 2>/dev/null || git rev-parse HEAD)"

echo ""
echo "=== Pre-Build Security Audit Summary ($OLD_BASE -> $TARGET_REF) ==="
COMMIT_COUNT="$(git rev-list --count "${OLD_BASE}..${TARGET_REF}" 2>/dev/null || echo 0)"
echo "Commits to absorb: $COMMIT_COUNT"

echo "-- Changed dependency manifests:"
git diff --name-only "${OLD_BASE}..${TARGET_REF}" -- package.json pnpm-lock.yaml mobile/package.json mobile/pnpm-lock.yaml | sed 's/^/  /' || true

echo "-- Changed native/ or config/scripts/ files:"
git diff --name-only "${OLD_BASE}..${TARGET_REF}" -- native config/scripts | sed 's/^/  /' || true

echo "-- Added central URLs or telemetry references in src/main/:"
git diff "${OLD_BASE}..${TARGET_REF}" -- src/main | grep -E '^\+.*(posthog|sentry|orca\.dev|onorca\.dev|telemetry)' | head -n 40 || true
echo "================================================================="
echo ""

echo "[sync-upstream] Rebasing custom/hardened onto $TARGET_REF..."
git checkout custom/hardened
if ! git rebase "$TARGET_REF"; then
  echo "" >&2
  echo "[sync-upstream] Rebase paused due to conflict." >&2
  echo "Resolve conflicts, then run 'git rebase --continue' (or 'git rebase --abort')." >&2
  exit 1
fi

echo "[sync-upstream] Done. custom/hardened is now rebased onto $TARGET_REF."
echo "Next step: review any audit output above, then run ./local-hardened/build-and-install.sh [--install]"
