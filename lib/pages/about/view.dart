import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/common/widgets/dialog/export_import.dart';
import 'package:PiliPlus/common/widgets/dialog/simple_dialog_option.dart';
import 'package:PiliPlus/common/widgets/flutter/list_tile.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/pages/setting/peace_mode_page.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
import 'package:PiliPlus/utils/cache_manager.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/update.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

class AboutPage extends StatefulWidget {
  const AboutPage({super.key, this.showAppBar = true});

  final bool showAppBar;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  final currentVersion =
      '${BuildConfig.versionName}+${BuildConfig.versionCode}';
  RxString cacheSize = ''.obs;

  late int _pressCount = 0;

  @override
  void initState() {
    super.initState();
    getCacheSize();
  }

  @override
  void dispose() {
    cacheSize.close();
    super.dispose();
  }

  void getCacheSize() {
    CacheManager.loadApplicationCache().then((res) {
      if (mounted) {
        cacheSize.value = res.formatSize;
      }
    });
  }

  void _showDialog() => showDialog(
    context: context,
    builder: (context) => AlertDialog(
      constraints: Style.dialogFixedConstraints,
      content: TextField(
        autofocus: true,
        onSubmitted: (value) {
          Get.back();
          if (value.isNotEmpty) {
            PiliScheme.routePushFromUrl(value);
          }
        },
      ),
    ),
  );

  Widget _buildSectionHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
      child: Text(
        title,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  Widget _buildCardGroup(ThemeData theme, List<Widget> children) {
    final scheme = theme.colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (i != children.length - 1) {
        items.add(
          Divider(
            height: 1,
            indent: 56,
            endIndent: 16,
            color: scheme.outlineVariant.withValues(alpha: 0.35),
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: items),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const style = TextStyle(fontSize: 15);
    final outline = scheme.onSurfaceVariant;
    final subTitleStyle = TextStyle(fontSize: 12.5, color: outline);
    final showAppBar = widget.showAppBar;
    final padding = MediaQuery.viewPaddingOf(context);
    final shortCommit = BuildConfig.commitHash.length > 9
        ? BuildConfig.commitHash.substring(0, 9)
        : BuildConfig.commitHash;

    return SimpleScaffold(
      appBar: showAppBar ? AppBar(title: const Text('关于')) : null,
      body: ListView(
        padding: EdgeInsets.only(
          left: showAppBar ? padding.left : 0,
          right: showAppBar ? padding.right : 0,
          top: 12,
          bottom: padding.bottom + 84,
        ),
        children: [
          // 品牌 Hero 展示区
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(
              children: [
                GestureDetector(
                  onTap: () {
                    if (++_pressCount == 5) {
                      _pressCount = 0;
                      _showDialog();
                    }
                  },
                  onSecondaryTap: PlatformUtils.isDesktop ? _showDialog : null,
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.shadow.withValues(alpha: 0.14),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset(
                        width: 96,
                        height: 96,
                        excludeFromSemantics: true,
                        cacheWidth: 96.cacheSize(context),
                        Assets.logo,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  ReadOnlyPolicy.appName,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '安静看视频的 B 站平和只读客户端',
                  style: theme.textTheme.bodyMedium?.copyWith(color: outline),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Update.checkUpdate(false),
                        onLongPress: () => Utils.copyText(currentVersion),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.tag_rounded,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'v$currentVersion',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: scheme.onSurface,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Obx(() {
                      final peaceOn = ReadOnlyPolicy.isPeaceMode;
                      return Material(
                        color: peaceOn
                            ? scheme.primaryContainer
                            : scheme.errorContainer,
                        borderRadius: BorderRadius.circular(999),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Get.to(() => const PeaceModePage()),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  peaceOn
                                      ? Icons.shield_rounded
                                      : Icons.warning_amber_rounded,
                                  size: 14,
                                  color: peaceOn
                                      ? scheme.onPrimaryContainer
                                      : scheme.onErrorContainer,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  peaceOn ? '平和保护中' : '非平和模式',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: peaceOn
                                        ? scheme.onPrimaryContainer
                                        : scheme.onErrorContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ],
            ),
          ),

          // 版本与保护组
          _buildSectionHeader(theme, '版本与保护'),
          _buildCardGroup(theme, [
            ListTile(
              onTap: () => Update.checkUpdate(false),
              onLongPress: () => Utils.copyText(currentVersion),
              onSecondaryTap: PlatformUtils.isMobile
                  ? null
                  : () => Utils.copyText(currentVersion),
              leading: const Icon(Icons.system_update_outlined),
              title: const Text('检查更新'),
              subtitle: Text('连接 PiliPeace 独立仓库检测新版本', style: subTitleStyle),
              trailing: Text(shortCommit, style: subTitleStyle),
            ),
            ListTile(
              onTap: () => Get.to(() => const PeaceModePage()),
              leading: const Icon(Icons.verified_user_outlined),
              title: const Text('平和模式与保护说明'),
              subtitle: Text('管理只读保护、细分偏好与内存拦截记录', style: subTitleStyle),
              trailing: Icon(Icons.chevron_right_rounded, color: outline),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('构建信息'),
              subtitle: Text(
                '${DateFormatUtils.format(BuildConfig.buildTime, format: DateFormatUtils.longFormatDs)} · $shortCommit',
                style: subTitleStyle,
              ),
              trailing: Icon(Icons.open_in_new, size: 16, color: outline),
              onTap: () => PageUtils.launchURL(
                ReadOnlyPolicy.forkCommitUrl(BuildConfig.commitHash),
              ),
              onLongPress: () => Utils.copyText(BuildConfig.commitHash),
              onSecondaryTap: PlatformUtils.isMobile
                  ? null
                  : () => Utils.copyText(BuildConfig.commitHash),
            ),
          ]),

          // 项目与开源组
          _buildSectionHeader(theme, '项目与开源'),
          _buildCardGroup(theme, [
            ListTile(
              onTap: () => PageUtils.launchURL(ReadOnlyPolicy.forkRepoUrl),
              leading: const Icon(Icons.code_rounded),
              title: const Text('PiliPeace 项目主页'),
              subtitle: Text(ReadOnlyPolicy.forkRepoUrl, style: subTitleStyle),
              trailing: Icon(Icons.open_in_new, size: 16, color: outline),
            ),
            ListTile(
              onTap: () => PageUtils.launchURL(ReadOnlyPolicy.forkReleasesUrl),
              leading: const Icon(Icons.new_releases_outlined),
              title: const Text('版本发布页 (Releases)'),
              subtitle: Text('查看历史版本与安装包', style: subTitleStyle),
              trailing: Icon(Icons.open_in_new, size: 16, color: outline),
            ),
            if (Platform.isAndroid)
              ListTile(
                onTap: AndroidHelper.openLinkVerifySettings,
                leading: const Icon(MdiIcons.linkBoxOutline),
                title: const Text('打开受支持的链接'),
                trailing: Icon(Icons.chevron_right_rounded, color: outline),
              ),
            ListTile(
              onTap: () => PageUtils.launchURL(ReadOnlyPolicy.forkIssuesUrl),
              leading: const Icon(Icons.feedback_outlined),
              title: const Text('问题反馈'),
              subtitle: Text('提交至 PiliPeace 仓库 Issues', style: subTitleStyle),
              trailing: Icon(Icons.open_in_new, size: 16, color: outline),
            ),
            ListTile(
              onTap: () => PageUtils.launchURL(ReadOnlyPolicy.upstreamRepoUrl),
              leading: const Icon(Icons.account_tree_outlined),
              title: const Text('上游项目致谢'),
              subtitle: Text(
                '基于 PiliPlus ${ReadOnlyPolicy.upstreamBaseRelease} (GPL-3.0)',
                style: subTitleStyle,
              ),
              trailing: Icon(Icons.open_in_new, size: 16, color: outline),
            ),
          ]),

          // 日志与数据维护组
          _buildSectionHeader(theme, '日志与数据维护'),
          _buildCardGroup(theme, [
            ListTile(
              onTap: () => Get.toNamed('/logs'),
              onLongPress: LoggerUtils.clearLogs,
              onSecondaryTap: PlatformUtils.isMobile
                  ? null
                  : LoggerUtils.clearLogs,
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('错误日志'),
              subtitle: Text('长按清除日志', style: subTitleStyle),
              trailing: Icon(Icons.chevron_right_rounded, color: outline),
            ),
            ListTile(
              onTap: () {
                if (cacheSize.value.isNotEmpty) {
                  showConfirmDialog(
                    context: context,
                    title: const Text('提示'),
                    content: const Text('该操作将清除图片及网络请求缓存数据，确认清除？'),
                    onConfirm: () async {
                      SmartDialog.showLoading(msg: '正在清除...');
                      try {
                        await CacheManager.clearLibraryCache();
                        SmartDialog.showToast('清除成功');
                      } catch (err) {
                        SmartDialog.showToast(err.toString());
                      } finally {
                        SmartDialog.dismiss();
                      }
                      getCacheSize();
                    },
                  );
                }
              },
              leading: const Icon(Icons.delete_outline),
              title: const Text('清除缓存'),
              subtitle: Obx(
                () => Text(
                  '图片及网络缓存 ${cacheSize.value}',
                  style: subTitleStyle,
                ),
              ),
            ),
            ListTile(
              title: const Text('导入/导出登录信息'),
              leading: const Icon(Icons.import_export_outlined),
              onTap: () => showImportExportDialog<Map<String, dynamic>>(
                context,
                title: '登录信息',
                localFileName: () => 'account',
                onExport: () =>
                    Utils.jsonEncoder.convert(Accounts.account.toMap()),
                onImport: Accounts.importJsonAccount,
              ),
            ),
            ListTile(
              title: const Text('导入/导出设置'),
              dense: false,
              leading: const Icon(Icons.import_export_outlined),
              onTap: () => showImportExportDialog<Map<String, dynamic>>(
                context,
                title: '设置',
                localFileName: () => 'setting_${DeviceUtils.platformName}',
                onExport: GStorage.exportAllSettings,
                onImport: GStorage.importAllJsonSettings,
              ),
            ),
            ListTile(
              title: const Text('导入/导出所有数据'),
              dense: false,
              leading: const Icon(Icons.archive_outlined),
              onTap: () => showDataImportExportDialog(context),
            ),
            ListTile(
              title: const Text('重置所有设置'),
              leading: const Icon(Icons.settings_backup_restore_outlined),
              onTap: () => showDialog(
                context: context,
                builder: (context) {
                  return SimpleDialog(
                    clipBehavior: Clip.hardEdge,
                    title: const Text('是否重置所有设置？'),
                    children: [
                      DialogOption(
                        onPressed: () async {
                          Get.back();
                          await Future.wait([
                            GStorage.setting.clear(),
                            GStorage.video.clear(),
                          ]);
                          SmartDialog.showToast('重置成功');
                        },
                        child: const Text('重置可导出的设置', style: style),
                      ),
                      DialogOption(
                        onPressed: () async {
                          Get.back();
                          await GStorage.clear();
                          SmartDialog.showToast('重置成功');
                        },
                        child: const Text('重置所有数据（含登录信息）', style: style),
                      ),
                    ],
                  );
                },
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
