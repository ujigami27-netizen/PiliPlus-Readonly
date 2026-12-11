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
  // 检查 PiliPeace 独立 Fork 最新 Release（绝不连向上游原版发版通道）
  static Future<void> checkUpdate([bool isAuto = true]) async {
    if (!ReadOnlyPolicy.allowForkUpdateCheck) {
      if (!isAuto) {
        SmartDialog.showToast(ReadOnlyPolicy.updateMessage);
      }
      return;
    }
    if (kDebugMode && isAuto) return;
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
      } else if (res.data is List && (res.data as List).isNotEmpty) {
        final first = (res.data as List).first;
        if (first is Map) {
          data = Map<String, dynamic>.from(first);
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
          final colorScheme = ColorScheme.of(context);
          Widget downloadBtn(String text, {String? ext}) => TextButton(
            onPressed: () => onDownload(releaseData, ext: ext),
            child: Text(text),
          );
          final bodyText = (releaseData['body'] ?? '').toString().trim();
          return AlertDialog(
            title: const Text('🎉 发现 PiliPeace 新版本'),
            content: SizedBox(
              height: 280,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${releaseData['tag_name']}',
                      style: const TextStyle(fontSize: 20),
                    ),
                    const SizedBox(height: 8),
                    if (bodyText.isNotEmpty) Text(bodyText),
                    TextButton(
                      onPressed: () => PageUtils.launchURL(
                        ReadOnlyPolicy.forkCommitsUrl,
                      ),
                      child: Text(
                        '点此查看完整更新 (commit) 内容',
                        style: TextStyle(color: colorScheme.primary),
                      ),
                    ),
                  ],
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
                    style: TextStyle(color: colorScheme.outline),
                  ),
                ),
              TextButton(
                onPressed: SmartDialog.dismiss,
                child: Text(
                  '取消',
                  style: TextStyle(color: colorScheme.outline),
                ),
              ),
              if (Platform.isWindows) ...[
                downloadBtn('zip', ext: 'zip'),
                downloadBtn('exe', ext: 'exe'),
              ] else if (Platform.isLinux) ...[
                downloadBtn('rpm', ext: 'rpm'),
                downloadBtn('deb', ext: 'deb'),
                downloadBtn('targz', ext: 'tar.gz'),
              ] else
                downloadBtn('下载安装包'),
            ],
          );
        },
      );
    } catch (e) {
      if (kDebugMode) debugPrint('failed to check update: $e');
      if (!isAuto) {
        _showManualReleasesDialog('检查更新失败，请检查网络连接或直接前往 GitHub Releases 查看最新版。');
      }
    }
  }

  static void _showManualReleasesDialog(String message) {
    SmartDialog.show(
      animationType: SmartAnimationType.centerFade_otherSlide,
      builder: (context) {
        final colorScheme = ColorScheme.of(context);
        return AlertDialog(
          title: const Text('检查更新'),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: SmartDialog.dismiss,
              child: Text(
                '取消',
                style: TextStyle(color: colorScheme.outline),
              ),
            ),
            TextButton(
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
  static Future<void> onDownload(Map<String, dynamic> data, {String? ext}) async {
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
