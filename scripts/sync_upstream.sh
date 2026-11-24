#!/usr/bin/env bash
set -euo pipefail

# 安全同步上游 PiliPlus 新版本的辅助脚本（从 readonly.config.json 读取参数，不写死）
# 用法：
#   ./scripts/sync_upstream.sh                # 默认拉取上游配置分支并做冲突预检
#   ./scripts/sync_upstream.sh 2.2.2          # 指定上游 tag 或 commit 做预检与建分支

CONFIG_FILE="readonly.config.json"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "未找到 $CONFIG_FILE，请在仓库根目录运行此脚本。" >&2
  exit 1
fi

UPSTREAM_REPO="${UPSTREAM_REPO:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['upstream']['repo'])")}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['upstream']['branch'])")}"
BASE_COMMIT="${BASE_COMMIT:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['upstream']['baseCommit'])")}"
TARGET_REF="${1:-upstream/$UPSTREAM_BRANCH}"
UPSTREAM_URL="https://github.com/${UPSTREAM_REPO}.git"

echo "==> 上游仓库: $UPSTREAM_URL (目标: $TARGET_REF)"
if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "$UPSTREAM_URL"
fi
git fetch upstream --tags

echo ""
echo "==> 1. 预检冲突重叠文件（只读版改动文件 ∩ 上游改动文件）"
RO_FILES=$(mktemp)
UP_FILES=$(mktemp)
trap 'rm -f "$RO_FILES" "$UP_FILES"' EXIT

git diff --name-only "${BASE_COMMIT}..HEAD" | sort -u > "$RO_FILES"
git diff --name-only "${BASE_COMMIT}..${TARGET_REF}" | sort -u > "$UP_FILES"

OVERLAP=$(comm -12 "$RO_FILES" "$UP_FILES" || true)
if [ -z "$OVERLAP" ]; then
  echo "好消息：没有重叠改动文件，预计可直接无冲突合并！"
else
  echo "以下文件同时被上游和只读版修改，合并时需重点核对："
  echo "$OVERLAP" | sed 's/^/  - /'
fi

SAFE_TAG=$(echo "$TARGET_REF" | tr '/:' '--')
SYNC_BRANCH="sync/upstream-${SAFE_TAG}"
echo ""
echo "==> 2. 建议下一步："
echo "  git checkout -b ${SYNC_BRANCH}"
echo "  git merge ${TARGET_REF}"
echo "  # 解决冲突后务必执行以下两道防线："
echo "  flutter analyze --no-fatal-infos --no-fatal-warnings"
echo "  flutter test test/readonly_interceptor_test.dart"
echo "  # 确认无误后更新 readonly.config.json 中的 baseRelease / baseCommit 并合并回 readonly。"
