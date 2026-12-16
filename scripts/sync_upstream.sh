#!/usr/bin/env bash
# Sync PiliPeace with upstream bggRGjQaUbCoE/PiliPlus cleanly.
set -euo pipefail

UPSTREAM_URL="https://github.com/bggRGjQaUbCoE/PiliPlus.git"

if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "$UPSTREAM_URL"
fi

echo "==> Fetching upstream/main..."
git fetch upstream main

echo "==> Merging upstream/main into current branch ($(git branch --show-current))..."
git merge --no-ff upstream/main -m "chore: merge upstream PiliPlus main into PiliPeace"

echo "==> Running PiliPeace verification..."
flutter pub get
dart analyze lib/peace/
flutter test test/peace_policy_test.dart
echo "==> Upstream sync complete!"
