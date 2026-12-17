import 'dart:async';

import 'package:PiliPlus/common/widgets/flutter/list_tile.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/peace/peace_config.dart';
import 'package:PiliPlus/peace/peace_dialogs.dart';
import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:PiliPlus/peace/peace_theme.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HapticFeedback;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

/// Settings page for PiliPeace Read-Only (Peace) Mode.
///
/// Built strictly with PiliPlus's native `SimpleScaffold`, `CustomScrollView`,
/// `ListTile`, and Material 3 `ColorScheme` + motion tokens (`medium2` 300ms /
/// `easeInOutCubicEmphasized`, `short4` 200ms) so visual style, motion, and
/// ergonomics remain cohesive across Light and Dark themes.
class PeaceSettingsPage extends StatefulWidget {
  const PeaceSettingsPage({super.key});

  @override
  State<PeaceSettingsPage> createState() => _PeaceSettingsPageState();
}

class _PeaceSettingsPageState extends State<PeaceSettingsPage> {
  static const Duration _m3Medium = Duration(milliseconds: 300);
  static const Duration _m3Short = Duration(milliseconds: 200);

  Timer? _countdownTicker;

  @override
  void initState() {
    super.initState();
    PeacePolicy.instance.checkAutoRevert();
    _countdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      PeacePolicy.instance.checkAutoRevert();
      if (!PeacePolicy.instance.isPeaceEnabled.value &&
          PeacePolicy.instance.unlockExpiresAt.value != null) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _countdownTicker?.cancel();
    super.dispose();
  }

  String _formatRemaining(Duration remaining) {
    final mins = remaining.inMinutes;
    final secs = remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  String _formatTimestamp(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _onToggleMaster(bool nextValue) async {
    HapticFeedback.selectionClick();
    if (nextValue) {
      PeacePolicy.instance.enablePeaceMode(showToast: true);
    } else {
      await showPeaceUnlockDialog(context);
    }
  }

  void _restoreAllCategories() {
    HapticFeedback.lightImpact();
    final policy = PeacePolicy.instance;
    for (final category in PeaceCategory.values) {
      if (!policy.categoryFlag(category).value) {
        policy.setCategoryEnabled(category, true);
      }
    }
    SmartDialog.showToast('已恢复全部 ${PeaceCategory.values.length} 项平和防护');
  }

  Future<void> _copyLogItem(PeaceBlockRecord item) async {
    HapticFeedback.lightImpact();
    await Clipboard.setData(
      ClipboardData(text: '${item.method} ${item.endpoint}'),
    );
    SmartDialog.showToast('已复制拦截路径：${item.endpoint}');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final outline = colorScheme.outline;
    final policy = PeacePolicy.instance;

    return SimpleScaffold(
      appBar: AppBar(title: const Text('PiliPeace 平和模式')),
      body: Obx(() {
        final enabled = policy.isPeaceEnabled.value;
        final remaining = policy.remainingUnlockDuration();
        final logs = policy.blockedLogs;
        final totalCategories = PeaceCategory.values.length;
        final activeCount = PeaceCategory.values
            .where((c) => policy.categoryFlag(c).value)
            .length;
        final isAllDisabledWhileOn = enabled && activeCount == 0;

        final Color bannerBg;
        final Color bannerFg;
        final Color bannerSubFg;
        final IconData bannerIcon;
        final String bannerTitle;
        final String bannerSubtitle;

        if (!enabled) {
          bannerBg = colorScheme.errorContainer;
          bannerFg = colorScheme.onErrorContainer;
          bannerSubFg = colorScheme.onErrorContainer.withValues(alpha: 0.85);
          bannerIcon = Icons.lock_open_outlined;
          bannerTitle = '平和模式已临时关闭';
          bannerSubtitle = remaining != null
              ? '剩余 ${_formatRemaining(remaining)} 后自动恢复平和模式'
              : policy.activeUnlockMode.value.label;
        } else if (isAllDisabledWhileOn) {
          bannerBg = colorScheme.tertiaryContainer;
          bannerFg = colorScheme.onTertiaryContainer;
          bannerSubFg = colorScheme.onTertiaryContainer.withValues(alpha: 0.85);
          bannerIcon = Icons.gpp_maybe_outlined;
          bannerTitle = '总开关已开启，但细分项均已关闭';
          bannerSubtitle = '当前 0/$totalCategories 项防护生效，可在下方一键恢复';
        } else {
          bannerBg = colorScheme.primaryContainer;
          bannerFg = colorScheme.onPrimaryContainer;
          bannerSubFg = colorScheme.onPrimaryContainer.withValues(alpha: 0.85);
          bannerIcon = Icons.verified_user_outlined;
          bannerTitle = '平和模式运行中（$activeCount/$totalCategories）';
          bannerSubtitle = '双层防护已就绪：界面隐藏写入入口，网络层拦截 HTTP/gRPC 写入';
        }

        return CustomScrollView(
          slivers: [
            ViewSliverSafeArea.bottom(
              sliver: SliverList.list(
                children: [
                  // Unified Material 3 status banner card
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: AnimatedContainer(
                      duration: _m3Medium,
                      curve: PeaceTheme.emphasizedCurve,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: bannerBg,
                        borderRadius: PeaceTheme.cardBorderRadius,
                      ),
                      child: Row(
                        children: [
                          AnimatedSwitcher(
                            duration: _m3Short,
                            switchInCurve: PeaceTheme.emphasizedDecelerate,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(scale: anim, child: child),
                            ),
                            child: Icon(
                              bannerIcon,
                              key: ValueKey(bannerIcon),
                              color: bannerFg,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: .start,
                              children: [
                                Text(
                                  bannerTitle,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: bannerFg,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  bannerSubtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: bannerSubFg,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AnimatedSize(
                            duration: _m3Short,
                            curve: PeaceTheme.emphasizedCurve,
                            child: !enabled
                                ? FilledButton.tonal(
                                    onPressed: () {
                                      HapticFeedback.lightImpact();
                                      policy.enablePeaceMode(showToast: true);
                                    },
                                    child: const Text('立即恢复'),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // Master switch card
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Material(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: PeaceTheme.cardBorderRadius,
                      clipBehavior: Clip.antiAlias,
                      child: SwitchListTile(
                        title: const Text('开启平和模式'),
                        subtitle: Text(
                          '关闭需经过 ${PeaceConfig.unlockCooldownSeconds} 秒冷静确认；默认保留点赞、投币、三连、收藏、关注与撤回止损',
                          style: TextStyle(fontSize: 13, color: outline),
                        ),
                        secondary: const Icon(Icons.shield_outlined),
                        value: enabled,
                        onChanged: _onToggleMaster,
                      ),
                    ),
                  ),

                  // Granular category section header with one-tap restore
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '精细拦截范围（$activeCount/$totalCategories）',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: _m3Short,
                          child: enabled && activeCount < totalCategories
                              ? TextButton(
                                  key: const ValueKey('restore_all'),
                                  onPressed: _restoreAllCategories,
                                  child: const Text('全部恢复'),
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey('restore_none'),
                                ),
                        ),
                      ],
                    ),
                  ),

                  // Grouped M3 surface card for granular category switches
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: AnimatedOpacity(
                      duration: _m3Medium,
                      curve: PeaceTheme.emphasizedCurve,
                      opacity: enabled ? 1.0 : 0.45,
                      child: Material(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: PeaceTheme.cardBorderRadius,
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: .min,
                          children: [
                            for (int i = 0; i < PeaceCategory.values.length; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  indent: 16,
                                  endIndent: 16,
                                  color: colorScheme.outlineVariant.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              SwitchListTile(
                                title: Text(PeaceCategory.values[i].title),
                                subtitle: Text(
                                  PeaceCategory.values[i].subtitle,
                                  style: TextStyle(fontSize: 13, color: outline),
                                ),
                                value: policy
                                    .categoryFlag(PeaceCategory.values[i])
                                    .value,
                                onChanged: enabled
                                    ? (val) {
                                        HapticFeedback.selectionClick();
                                        policy.setCategoryEnabled(
                                          PeaceCategory.values[i],
                                          val,
                                        );
                                      }
                                    : null,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // In-memory blocked request diagnostics
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: colorScheme.surfaceContainerLow,
                      borderRadius: PeaceTheme.cardBorderRadius,
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: .min,
                        children: [
                          ListTile(
                            leading: const Icon(Icons.history_outlined),
                            title: Text('本次运行拦截记录 (${logs.length})'),
                            subtitle: Text(
                              '仅保存在内存中，点击条目可复制接口路径，退出后自动清空',
                              style: TextStyle(fontSize: 13, color: outline),
                            ),
                            trailing: logs.isNotEmpty
                                ? TextButton(
                                    onPressed: () {
                                      HapticFeedback.lightImpact();
                                      policy.clearBlockedLogs();
                                      SmartDialog.showToast('已清空本次拦截记录');
                                    },
                                    child: const Text('清空'),
                                  )
                                : null,
                          ),
                          if (logs.isEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '暂无拦截记录',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: outline,
                                  ),
                                ),
                              ),
                            )
                          else
                            for (final item in logs.take(30)) ...[
                              Divider(
                                height: 1,
                                thickness: 1,
                                indent: 16,
                                endIndent: 16,
                                color: colorScheme.outlineVariant.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                              ListTile(
                                dense: true,
                                onTap: () => _copyLogItem(item),
                                leading: Text(
                                  _formatTimestamp(item.timestamp),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: outline,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.reason,
                                        style: theme.textTheme.bodyMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.secondaryContainer,
                                        borderRadius: BorderRadius.circular(PeaceTheme.radiusSm),
                                      ),
                                      child: Text(
                                        item.category.title,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colorScheme
                                                  .onSecondaryContainer,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  '${item.method} ${item.endpoint}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: outline,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
