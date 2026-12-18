<#
.SYNOPSIS
    PiliPeace 独立构建期补丁脚本（不侵入上游 lib/scripts/patch.ps1）。
    必须在 `pwsh lib/scripts/patch.ps1 android` 与 `flutter pub get` 之后运行。

.DESCRIPTION
    1. 修补外部依赖 `getx` 的 `get_transition_mixin.dart`，使 `Transition.native`
       委托给 `Theme.of(context).pageTransitionsTheme.buildTransitions<T>(...)`
       （而非硬编码 `ZoomPageTransitionsBuilder`），从而使 Android 预测性返回手势真正生效。
    2. 同时修补 `material_ui`（实际运行生效）与 Flutter SDK 中的
       `predictive_back_page_transitions_builder.dart`，修复嵌套路由弹出后滑动边缘方向
       因空 `currentBackEvent` 未重算导致的预测性返回动画方向错乱问题。
    3. 全程幂等：已应用则跳过；若上游更新导致上下文不匹配则显式抛错，杜绝静默失效。
#>
param()

$ErrorActionPreference = 'Stop'

function Resolve-PubCacheDir {
    if ($env:PUB_CACHE -and (Test-Path $env:PUB_CACHE)) {
        return $env:PUB_CACHE
    }
    if ($IsWindows -or ($env:OS -eq 'Windows_NT')) {
        $winDefault = Join-Path $env:LOCALAPPDATA 'Pub\Cache'
        if (Test-Path $winDefault) { return $winDefault }
    }
    $unixDefault = Join-Path $HOME '.pub-cache'
    if (Test-Path $unixDefault) { return $unixDefault }
    throw '未找到 pub cache 目录，请确认已执行 flutter pub get 或设置 PUB_CACHE。'
}

function Apply-ExactPatch {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$Marker,
        [Parameter(Mandatory = $true)][string]$OldBlock,
        [Parameter(Mandatory = $true)][string]$NewBlock,
        [Parameter(Mandatory = $true)][string]$Label
    )

    if (-not (Test-Path $FilePath)) {
        throw "[$Label] 目标文件不存在: $FilePath"
    }

    $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
    if ($raw.Contains($Marker)) {
        Write-Host "[OK] $Label 已应用（幂等跳过）: $FilePath"
        return
    }

    $usesCrlf = $raw.Contains("`r`n")
    $normalized = $raw -replace "`r`n", "`n"
    $oldNorm = $OldBlock -replace "`r`n", "`n"
    $newNorm = $NewBlock -replace "`r`n", "`n"

    if (-not $normalized.Contains($oldNorm)) {
        throw "[$Label] 未匹配到预期代码段（可能上游依赖已升级），请检查文件: $FilePath"
    }

    $idx = $normalized.IndexOf($oldNorm, [System.StringComparison]::Ordinal)
    $updated = $normalized.Substring(0, $idx) + $newNorm + $normalized.Substring($idx + $oldNorm.Length)
    if ($usesCrlf) {
        $updated = $updated -replace "`n", "`r`n"
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($FilePath, $updated, $utf8NoBom)
    Write-Host "[PATCHED] $Label 成功应用: $FilePath"
}

$pubCache = Resolve-PubCacheDir
Write-Host "Using PUB_CACHE: $pubCache"

# ---- 补丁 1：getx Transition.native 遵循 ThemeData.pageTransitionsTheme ----
$getxDirs = Get-ChildItem (Join-Path $pubCache 'git') -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like 'getx-*' }

if (-not $getxDirs) {
    throw "未在 $pubCache/git 下找到 getx-* 依赖目录，请先运行 flutter pub get。"
}

$getxMarker = 'PiliPeace: defer Transition.native to ThemeData.pageTransitionsTheme'
$getxOld = @'
      case Transition.native:
        if (Platform.isIOS || Platform.isMacOS) {
          return CupertinoRouteTransitionMixin.buildPageTransitions<T>(
            rawRoute,
            context,
            animation,
            secondaryAnimation,
            child,
          );
        }
        return const ZoomPageTransitionsBuilder().buildTransitions(
          rawRoute,
          context,
          animation,
          secondaryAnimation,
          child,
        );
'@
$getxNew = @'
      case Transition.native:
        // PiliPeace: defer Transition.native to ThemeData.pageTransitionsTheme
        // so Android uses PredictiveBackPageTransitionsBuilder natively.
        return Theme.of(context).pageTransitionsTheme.buildTransitions<T>(
          rawRoute,
          context,
          animation,
          secondaryAnimation,
          child,
        );
'@

foreach ($dir in $getxDirs) {
    $mixinFile = Join-Path $dir.FullName 'lib/get_navigation/src/routes/get_transition_mixin.dart'
    if (Test-Path $mixinFile) {
        Apply-ExactPatch -FilePath $mixinFile -Marker $getxMarker -OldBlock $getxOld -NewBlock $getxNew -Label 'getx-native-transition'
    }
}

# ---- 补丁 2：修复嵌套路由弹出后预测性返回手势边缘方向未重算 ----
$pbMarker = 'widget.currentBackEvent?.swipeEdge != oldWidget.currentBackEvent?.swipeEdge'
$pbOld = @'
    if (widget.phase != oldWidget.phase && widget.phase == _PredictiveBackPhase.commit) {
      _updateAnimations(MediaQuery.sizeOf(context));
    }
'@
$pbNew = @'
    // PiliPeace: recompute swipe edge animation when a real gesture event arrives
    // after a nested route pop rebuilt this widget with a null back event.
    if ((widget.phase != oldWidget.phase && widget.phase == _PredictiveBackPhase.commit) ||
        (widget.currentBackEvent != null &&
            widget.currentBackEvent?.swipeEdge != oldWidget.currentBackEvent?.swipeEdge)) {
      _updateAnimations(MediaQuery.sizeOf(context));
    }
'@

# 2a. 修补实际运行使用的 material_ui 包（必须成功）
$materialDirs = Get-ChildItem (Join-Path $pubCache 'hosted/pub.dev') -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -like 'material_ui-*' }

if (-not $materialDirs) {
    throw "未在 $pubCache/hosted/pub.dev 下找到 material_ui-* 依赖目录，请先运行 flutter pub get。"
}

foreach ($dir in $materialDirs) {
    $pbFile = Join-Path $dir.FullName 'lib/src/predictive_back_page_transitions_builder.dart'
    Apply-ExactPatch -FilePath $pbFile -Marker $pbMarker -OldBlock $pbOld -NewBlock $pbNew -Label 'material_ui-predictive-back'
}

# 2b. 若 FLUTTER_ROOT 可用，同步修补 Flutter SDK 本体保持一致
$flutterRoot = $env:FLUTTER_ROOT
if (-not $flutterRoot) {
    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($flutterCmd) {
        $flutterRoot = Split-Path (Split-Path $flutterCmd.Source -Parent) -Parent
    }
}
if ($flutterRoot) {
    $sdkPbFile = Join-Path $flutterRoot 'packages/flutter/lib/src/material/predictive_back_page_transitions_builder.dart'
    if (Test-Path $sdkPbFile) {
        Apply-ExactPatch -FilePath $sdkPbFile -Marker $pbMarker -OldBlock $pbOld -NewBlock $pbNew -Label 'flutter-sdk-predictive-back'
    }
}

Write-Host 'All PiliPeace predictive-back patches verified.'
