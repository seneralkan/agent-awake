#!/usr/bin/env bash
# One-command release: ./scripts/ship.sh 1.1.0
# Tags vX.Y.Z on the current main and pushes. The Release workflow then builds the app,
# publishes the GitHub release and bumps the Homebrew cask in <owner>/homebrew-tap.
# A beta (./scripts/ship.sh 2.0.0-beta.1) can be tagged from any branch: it is published as a prerelease
# and bumps the agentawake@beta cask instead.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: ./scripts/ship.sh X.Y.Z[-beta.N]}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-(alpha|beta|rc)\.[0-9]+)?$ ]] || { echo "version must look like 1.2.3 or 1.2.3-beta.1"; exit 1; }
BRANCH="$(git branch --show-current)"
[[ "$VERSION" == *-* || "$BRANCH" == "main" ]] || { echo "switch to main first (only a beta ships from another branch)"; exit 1; }
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "commit or stash your changes first"; exit 1; }
git fetch -q origin "$BRANCH"
[[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$BRANCH")" ]] || { echo "$BRANCH is not in sync with origin/$BRANCH (pull or push first)"; exit 1; }
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && { echo "tag v$VERSION already exists"; exit 1; }

git tag -a "v$VERSION" -m "AgentAwake $VERSION"
git push -q origin "v$VERSION"
echo "Pushed v$VERSION. Follow the release: gh run watch \$(gh run list --workflow Release --limit 1 --json databaseId -q '.[0].databaseId')"
