#!/usr/bin/env bash
set -euo pipefail

# 安全同步上游 PiliPlus 新版本的辅助脚本（从 readonly.config.json 读取参数，不写死）
# 用法：
#   ./scripts/sync_upstream.sh                  # 拉取上游配置分支并做冲突预检（只读不改分支）
#   ./scripts/sync_upstream.sh 2.2.2            # 指定上游 tag 或 commit 做冲突预检
#   ./scripts/sync_upstream.sh --auto [2.2.2]   # 自动切同步分支、合并、更新配置并跑 analyze + 防回归测试

CONFIG_FILE="readonly.config.json"
if [ ! -f "$CONFIG_FILE" ]; then
  echo "未找到 $CONFIG_FILE，请在仓库根目录运行此脚本。" >&2
  exit 1
fi

AUTO_MODE="false"
if [ "${1:-}" = "--auto" ]; then
  AUTO_MODE="true"
  shift
fi

UPSTREAM_REPO="${UPSTREAM_REPO:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['repo'])")}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['branch'])")}"
BASE_COMMIT="${BASE_COMMIT:-$(python3 -c "import json; print(json.load(open('$CONFIG_FILE', encoding='utf-8'))['upstream']['baseCommit'])")}"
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
echo "==> 1. 预检冲突重叠文件（只读版改动文件 ∩ 上游改动文件）"
RO_FILES=$(mktemp)
UP_FILES=$(mktemp)
trap 'rm -f "$RO_FILES" "$UP_FILES"' EXIT

git diff --name-only "${BASE_COMMIT}..HEAD" | sort -u > "$RO_FILES"
git diff --name-only "${BASE_COMMIT}..${TARGET_COMMIT}" | sort -u > "$UP_FILES"

OVERLAP=$(comm -12 "$RO_FILES" "$UP_FILES" || true)
if [ -z "$OVERLAP" ]; then
  echo "好消息：没有重叠改动文件，预计可直接无冲突合并！"
else
  echo "以下文件同时被上游和只读版修改，合并时需重点核对："
  echo "$OVERLAP" | sed 's/^/  - /'
fi

SAFE_TAG=$(echo "$TARGET_REF" | tr '/: ' '---')
SYNC_BRANCH="sync/upstream-${SAFE_TAG}"

if [ "$AUTO_MODE" != "true" ]; then
  echo ""
  echo "==> 2. 建议下一步（或直接附加 --auto 参数自动执行）："
  echo "  git checkout -b ${SYNC_BRANCH}"
  echo "  git merge ${TARGET_REF}"
  echo "  # 解决冲突后务必执行以下两道防线："
  echo "  flutter analyze --no-fatal-infos --no-fatal-warnings"
  echo "  flutter test test/readonly_interceptor_test.dart"
  echo "  # 确认无误后更新 readonly.config.json 中的 baseRelease / baseCommit 并合并回 readonly。"
  exit 0
fi

if [ -n "$(git status --porcelain)" ]; then
  echo "当前工作区有未提交改动，请先提交或暂存后再使用 --auto 模式。" >&2
  exit 1
fi

echo ""
echo "==> 2. 创建同步分支 ${SYNC_BRANCH} 并尝试自动合并..."
git checkout -B "$SYNC_BRANCH"
if ! git merge --no-edit --no-ff "$TARGET_COMMIT" -m "chore: 同步上游 PiliPlus ${TARGET_REF}"; then
  echo ""
  echo "检测到合并冲突，请解决以下文件后提交并手动跑两道校验：" >&2
  git diff --name-only --diff-filter=U | sed 's/^/  - /' >&2
  exit 1
fi

CLEAN_REL="${TARGET_REF#upstream/}"
CLEAN_REL="${CLEAN_REL#v}"
python3 - "$CLEAN_REL" "$TARGET_COMMIT" <<'PY'
import json, sys
rel, commit = sys.argv[1], sys.argv[2]
path = 'readonly.config.json'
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
  git commit -m "chore: 更新上游基线至 ${TARGET_REF}"
fi

echo ""
echo "==> 3. 运行静态分析与全库穷举防回归守护测试..."
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test test/readonly_interceptor_test.dart

echo ""
echo "全部校验通过！你可以将分支 ${SYNC_BRANCH} 合并回 readonly 并推送触发构建发布。"
