#!/usr/bin/env bash
set -euo pipefail

# PiliPeace 上游 PiliPlus 安全同步脚本（配置读取自 pilipeace.config.json）
# 用法：
#   ./scripts/sync_upstream.sh                  # 拉取上游主分支并做冲突预检（不改动本地分支）
#   ./scripts/sync_upstream.sh 2.2.2            # 指定上游 tag 或 commit 做冲突预检
#   ./scripts/sync_upstream.sh --auto [2.2.2]   # 自动创建同步分支、合并、更新基线并跑分析与单测

CONFIG_FILE="pilipeace.config.json"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "未找到 $CONFIG_FILE，请在仓库根目录执行此脚本。" >&2
  exit 1
fi

AUTO_MODE="false"
if [ "${1:-}" = "--auto" ]; then
  AUTO_MODE="true"
  shift
fi

UPSTREAM_REPO=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['repo'])")
UPSTREAM_BRANCH=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['branch'])")
BASE_COMMIT=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['baseCommit'])")
TARGET_REF="${1:-upstream/$UPSTREAM_BRANCH}"
UPSTREAM_URL="https://github.com/${UPSTREAM_REPO}.git"

echo "==> 上游仓库: $UPSTREAM_URL (目标: $TARGET_REF)"
if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "$UPSTREAM_URL"
fi
git fetch upstream --tags
git fetch upstream "$UPSTREAM_BRANCH"

TARGET_COMMIT=$(git rev-parse "${TARGET_REF}^{commit}")
echo "==> 目标提交: $TARGET_COMMIT"

echo ""
echo "==> 1. 预检改动重叠文件（PiliPeace 改动 ∩ 上游改动）"
RO_FILES=$(mktemp)
UP_FILES=$(mktemp)
trap 'rm -f "$RO_FILES" "$UP_FILES"' EXIT

git diff --name-only "${BASE_COMMIT}..HEAD" | sort -u > "$RO_FILES"
git diff --name-only "${BASE_COMMIT}..${TARGET_COMMIT}" | sort -u > "$UP_FILES"

OVERLAP=$(comm -12 "$RO_FILES" "$UP_FILES" || true)
if [ -z "$OVERLAP" ]; then
  echo "无重叠改动文件，预计可直接无冲突合并。"
else
  echo "以下文件同时被上游与 PiliPeace 修改，合并时请重点核对："
  echo "$OVERLAP" | sed 's/^/  - /'
fi

SAFE_TAG=$(echo "$TARGET_REF" | tr '/: ' '---')
SYNC_BRANCH="sync/upstream-${SAFE_TAG}"

if [ "$AUTO_MODE" != "true" ]; then
  echo ""
  echo "==> 2. 建议下一步（或附加 --auto 自动执行）："
  echo "  git checkout -b ${SYNC_BRANCH}"
  echo "  git merge ${TARGET_REF}"
  echo "  flutter analyze --no-pub lib/peace lib/utils/theme_utils.dart lib/pages/main/view.dart test/peace_policy_test.dart"
  echo "  flutter test --no-pub test/peace_policy_test.dart"
  exit 0
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "当前工作区有未提交改动，请先提交或暂存后再使用 --auto 模式。" >&2
  exit 1
fi

echo ""
echo "==> 2. 创建同步分支 ${SYNC_BRANCH} 并执行无冲突合并..."
git checkout -B "$SYNC_BRANCH"
if ! git merge --no-edit --no-ff "$TARGET_COMMIT" -m "chore(peace): sync upstream PiliPlus ${TARGET_REF}"; then
  echo "检测到合并冲突，请解决以下文件后执行静态分析与单测：" >&2
  git diff --name-only --diff-filter=U | sed 's/^/  - /' >&2
  exit 1
fi

CLEAN_REL="${TARGET_REF#upstream/}"
CLEAN_REL="${CLEAN_REL#v}"
python3 - "$CLEAN_REL" "$TARGET_COMMIT" <<'PY'
import json, sys
rel, commit = sys.argv[1], sys.argv[2]
path = 'pilipeace.config.json'
with open(path, 'r', encoding='utf-8') as f:
    data = json.load(f)
if rel and rel != data['upstream'].get('branch'):
    data['upstream']['baseRelease'] = rel
data['upstream']['baseCommit'] = commit
with open(path, 'w', encoding='utf-8') as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write('\n')
PY

if ! git diff --quiet "$CONFIG_FILE"; then
  git add "$CONFIG_FILE"
  git commit -m "chore(peace): update upstream baseline to PiliPlus ${TARGET_REF}"
fi

echo ""
echo "==> 3. 运行静态分析与只读防回归单元测试..."
flutter analyze --no-pub lib/peace lib/utils/theme_utils.dart lib/pages/main/view.dart test/peace_policy_test.dart
flutter test --no-pub test/peace_policy_test.dart

echo ""
echo "全部校验通过！可将 ${SYNC_BRANCH} 合并回 peace 并推送触发构建。"
