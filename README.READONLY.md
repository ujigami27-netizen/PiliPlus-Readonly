# PiliPlus 只读版（ReadOnly Fork）

从 [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 分出来的一个
**只能看、不能发** 的版本：所有对外输出的社交功能全部移除，观看、搜索、收藏、
投币、看评论、看弹幕都保留。

## 去掉了什么

| 分类 | 处理 |
| --- | --- |
| 发评论 | 评论悬浮按钮移除，评论列表仍可阅读 |
| 评论互动 | 回复、点赞、点踩按钮移除；接口同时被拦截 |
| 弹幕 | 播放器与竖屏页「发弹幕」入口移除；直播间发言入口移除 |
| 点赞 / 点踩 | 视频页、番剧页按钮移除 |
| 三连 | 接口拦截（投币不再附带点赞，「同时点赞」选项也去掉） |
| 关注 / 拉黑 | 视频页关注按钮、用户页关注按钮移除，统一入口直接返回 |
| 私信 | 用户页私信按钮移除 |
| 分享 | 统一分享入口改为提示 |
| 发布动态 | 发布/转发接口拦截，「动态」标签页从底部导航和用户页移除 |
| 消息 / 动态页 | 首页消息入口、「我的」页动态/关注/粉丝入口移除 |
| 举报 | 接口拦截 |

## 保住了什么

- 视频、番剧、直播、音频、文章的观看与播放
- 搜索、历史、稍后再看、收藏（含新建收藏夹）
- 投币（但永不附带点赞）
- 看评论、看弹幕、看动态内容（如果通过别的入口进来）

## 两道防线

1. **界面层**：入口直接不渲染或不可点。
2. **网络层**：`lib/http/readonly_interceptor.dart` 会拦下表里的所有写接口，
   即使某个入口漏了，请求也发不出去，只会提示「只读版已移除该功能」。

被拦截的路径集中在 `ReadOnlyInterceptor.blockedPaths`，要放开某个功能，
删掉对应一行即可。

## 怎么打包

改动的核心都在 `lib/`，不需要改原生工程。

### 用 GitHub Actions（推荐）

Fork 本仓库后，进入 **Actions → Build ReadOnly APK → Run workflow**，
等几分钟，在运行结果页下载 `PiliPlus-ReadOnly-arm64` 工件就是 APK。

本仓库带了两条流水线，都在 Actions 页面手动触发：

| 流水线 | 流程 | 什么时候用 |
| --- | --- | --- |
| **Build ReadOnly APK** | 打 Flutter 补丁 → 写版本号 → pub get → analyze → 可选签名 → build | 默认用这个 |
| **Build ReadOnly APK (lite)** | pub get → 可选签名 → build（跳过补丁和 analyze） | 主流水线挂在 patch/analyze 时兜底 |

版本号由上游的 `lib/scripts/build.ps1` 生成（`versionCode = git rev-list --count HEAD`），
所以 `pili_release.json` 里的版本信息是真实的，不是 SNAPSHOT。

### 签名（想要能覆盖安装就必须配）

不配 secrets 时会回退到 **debug 签名**。GitHub Actions 每次都是全新虚拟机，
debug keystore 每次重新生成，**每个 APK 签名都不同，无法覆盖安装**，只能卸载重装。

要固定签名，在仓库 **Settings → Secrets and variables → Actions** 里加 4 个 secret：

| Secret | 值 |
| --- | --- |
| `SIGN_KEYSTORE_BASE64` | `readonly.jks` 的 base64（一行，不要换行） |
| `KEYSTORE_PASSWORD` | 生成 keystore 时的 store 密码 |
| `KEY_ALIAS` | 别名 |
| `KEY_PASSWORD` | 生成 keystore 时的 key 密码 |

仓库里不要提交 `.jks` 本身。

### 本地打包

```bash
flutter --version          # 需要 3.47.9
flutter pub get
flutter build apk --release --target-platform android-arm64
```

产物：`build/app/outputs/flutter-apk/app-release.apk`

## 第一次跑流水线可能遇到的坑

| 现象 | 处理 |
| --- | --- |
| `Patch Flutter SDK` 步骤失败 | 用 **lite** 流水线；android 端的补丁都是 Flutter 框架行为补丁，跳过一般不影响编译 |
| `Analyze` 步骤失败 | 日志里看 `error •` 行，那才是真错误；`info`/`warning` 不致命 |
| 找不到 android-37 / compileSdk 37 | 上游 `android/app/build.gradle.kts` 用 `compileSdk = 37`，如果 runner 镜像没有，把这一行和 `targetSdk` 临时改成 35 |
| 每次构建都要卸载重装 | 没配签名的 4 个 secret，见上面「签名」一节 |
| 安装时报「应用未安装」 | 手机上有官方版同包名且签名不同；本版本包名带 `.dev`，正常不会冲突 |

## 注意

- 包名带 `.dev` 后缀（构建时 `--android-project-arg dev=1`），可以和官方版共存。
- 本仓库与 B 站官方无关，仅供个人自用。
