import 'dart:io' show Platform;

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

abstract final class Update {
  static bool _checking = false;

  // 检查 PiliPeace 独立 Fork 最新 Release（绝不连向上游原版发版通道）
  static Future<void> checkUpdate([bool isAuto = true]) async {
    if (!ReadOnlyPolicy.allowForkUpdateCheck) {
      if (!isAuto) {
        SmartDialog.showToast(ReadOnlyPolicy.updateMessage);
      }
      return;
    }
    if (kDebugMode && isAuto) return;
    if (_checking) {
      if (!isAuto) {
        SmartDialog.showToast('正在检查更新，请稍候');
      }
      return;
    }
    _checking = true;
    SmartDialog.dismiss();
    try {
      final res = await Request().get(
        ReadOnlyPolicy.forkReleasesApiUrl,
        options: Options(
          headers: {
            'user-agent': BrowserUa.mob,
            'accept': 'application/vnd.github+json',
          },
          extra: {'account': const NoAccount()},
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final status = res.statusCode ?? 0;
      if (status <= 0 || status >= 500) {
        if (!isAuto) {
          _showManualReleasesDialog('检查更新失败，请检查网络连接或直接前往 GitHub Releases 查看最新版。');
        }
        return;
      }
      if (status == 401 || status == 403 || status == 404) {
        if (!isAuto) {
          _showManualReleasesDialog(
            '无法直接获取更新信息（若仓库为私有或接口受限，请前往 GitHub Releases 页面查看并下载最新版本）。',
          );
        }
        return;
      }

      Map<String, dynamic>? data;
      if (res.data is Map) {
        data = Map<String, dynamic>.from(res.data as Map);
      } else if (res.data is List) {
        for (final item in res.data as List) {
          if (item is Map &&
              item['draft'] != true &&
              item['prerelease'] != true) {
            data = Map<String, dynamic>.from(item);
            break;
          }
        }
      }
      if (data == null || data['tag_name'] == null) {
        if (!isAuto) {
          SmartDialog.showToast('检查更新失败，GitHub接口未返回有效版本，请检查网络');
        }
        return;
      }

      final hasUpdate = ReadOnlyPolicy.isNewerForkRelease(
        release: data,
        currentBuildTime: BuildConfig.buildTime,
        currentCommitHash: BuildConfig.commitHash,
      );
      if (!hasUpdate) {
        if (!isAuto) {
          SmartDialog.showToast('已是最新版本');
        }
        return;
      }

      final releaseData = data;
      SmartDialog.show(
        animationType: SmartAnimationType.centerFade_otherSlide,
        builder: (context) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          Widget downloadBtn(String text, {String? ext, bool primary = false}) {
            if (primary) {
              return FilledButton.tonal(
                onPressed: () => onDownload(releaseData, ext: ext),
                child: Text(text),
              );
            }
            return TextButton(
              onPressed: () => onDownload(releaseData, ext: ext),
              child: Text(text),
            );
          }

          final bodyText = (releaseData['body'] ?? '').toString().trim();
          return AlertDialog(
            icon: Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.system_update_rounded,
                color: scheme.onPrimaryContainer,
                size: 24,
              ),
            ),
            title: const Text('发现 PiliPeace 新版本'),
            content: SizedBox(
              width: 320,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${releaseData['tag_name']}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (bodyText.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.4,
                              ),
                            ),
                          ),
                          child: Text(
                            bodyText,
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.5,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => PageUtils.launchURL(
                          ReadOnlyPolicy.forkCommitsUrl,
                        ),
                        icon: const Icon(Icons.history_rounded, size: 16),
                        label: const Text('查看完整更新 (commit) 记录'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              if (isAuto)
                TextButton(
                  onPressed: () {
                    SmartDialog.dismiss();
                    GStorage.setting.put(SettingBoxKey.autoUpdate, false);
                  },
                  child: Text(
                    '不再提醒',
                    style: TextStyle(color: scheme.outline),
                  ),
                ),
              TextButton(
                onPressed: SmartDialog.dismiss,
                child: Text(
                  '稍后再说',
                  style: TextStyle(color: scheme.outline),
                ),
              ),
              if (Platform.isWindows) ...[
                downloadBtn('zip', ext: 'zip'),
                downloadBtn('exe', ext: 'exe', primary: true),
              ] else if (Platform.isLinux) ...[
                downloadBtn('rpm', ext: 'rpm'),
                downloadBtn('deb', ext: 'deb'),
                downloadBtn('tar.gz', ext: 'tar.gz', primary: true),
              ] else
                downloadBtn('下载安装包', primary: true),
            ],
          );
        },
      );
    } catch (e) {
      if (kDebugMode) debugPrint('failed to check update: $e');
      if (!isAuto) {
        _showManualReleasesDialog('检查更新失败，请检查网络连接或直接前往 GitHub Releases 查看最新版。');
      }
    } finally {
      _checking = false;
    }
  }

  static void _showManualReleasesDialog(String message) {
    SmartDialog.show(
      animationType: SmartAnimationType.centerFade_otherSlide,
      builder: (context) {
        final scheme = ColorScheme.of(context);
        return AlertDialog(
          icon: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.open_in_browser_rounded,
              color: scheme.onSecondaryContainer,
              size: 22,
            ),
          ),
          title: const Text('前往 Releases 获取更新'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: SmartDialog.dismiss,
              child: Text(
                '取消',
                style: TextStyle(color: scheme.outline),
              ),
            ),
            FilledButton.tonal(
              onPressed: () {
                SmartDialog.dismiss();
                PageUtils.launchURL(ReadOnlyPolicy.forkReleasesUrl);
              },
              child: const Text('前往 Releases'),
            ),
          ],
        );
      },
    );
  }

  // 下载适用于当前系统的独立 Fork 安装包
  static Future<void> onDownload(
    Map<String, dynamic> data, {
    String? ext,
  }) async {
    SmartDialog.dismiss();
    try {
      String? downloadUrl;
      if (Platform.isAndroid) {
        final androidInfo = await DeviceInfoPlugin().androidInfo;
        downloadUrl = ReadOnlyPolicy.pickForkReleaseAssetUrl(
          data,
          platform: 'android',
          supportedAbis: androidInfo.supportedAbis,
          ext: ext,
        );
      } else {
        downloadUrl = ReadOnlyPolicy.pickForkReleaseAssetUrl(
          data,
          platform: Platform.operatingSystem,
          ext: ext,
        );
      }
      final fallbackUrl = (data['html_url'] ?? '').toString().trim();
      PageUtils.launchURL(
        downloadUrl ??
            (fallbackUrl.isNotEmpty
                ? fallbackUrl
                : ReadOnlyPolicy.forkLatestReleaseUrl),
      );
    } catch (e) {
      if (kDebugMode) debugPrint('download error: $e');
      PageUtils.launchURL(ReadOnlyPolicy.forkLatestReleaseUrl);
    }
  }
}
