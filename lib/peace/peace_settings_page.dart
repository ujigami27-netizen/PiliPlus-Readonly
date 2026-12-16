import 'dart:async';

import 'package:PiliPlus/common/widgets/flutter/list_tile.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/peace/peace_config.dart';
import 'package:PiliPlus/peace/peace_dialogs.dart';
import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

/// Settings page for PiliPeace Read-Only (Peace) Mode.
///
/// Built strictly with PiliPlus's native `SimpleScaffold`, `CustomScrollView`,
/// `ListTile`, and `ColorScheme` tokens so visual style, motion, and ergonomics
/// remain 100% consistent with the rest of the app.
class PeaceSettingsPage extends StatefulWidget {
  const PeaceSettingsPage({super.key});

  @override
  State<PeaceSettingsPage> createState() => _PeaceSettingsPageState();
}

class _PeaceSettingsPageState extends State<PeaceSettingsPage> {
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
    if (nextValue) {
      PeacePolicy.instance.enablePeaceMode(showToast: true);
    } else {
      await showPeaceUnlockDialog(context);
    }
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

        return CustomScrollView(
          slivers: [
            ViewSliverSafeArea.bottom(
              sliver: SliverList.list(
                children: [
                  // Unified status banner card
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: enabled
                            ? colorScheme.primaryContainer.withValues(
                                alpha: 0.45,
                              )
                            : colorScheme.errorContainer.withValues(
                                alpha: 0.45,
                              ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            enabled
                                ? Icons.verified_user_outlined
                                : Icons.lock_open_outlined,
                            color: enabled
                                ? colorScheme.primary
                                : colorScheme.error,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: .start,
                              children: [
                                Text(
                                  enabled ? '平和模式运行中' : '平和模式已临时关闭',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  enabled
                                      ? '双层防护已就绪：界面隐藏写入入口，网络层拦截 HTTP/gRPC 写入'
                                      : remaining != null
                                      ? '剩余 ${_formatRemaining(remaining)} 后自动恢复平和模式'
                                      : policy.activeUnlockMode.value.label,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!enabled)
                            TextButton(
                              onPressed: () =>
                                  policy.enablePeaceMode(showToast: true),
                              child: const Text('立即恢复'),
                            ),
                        ],
                      ),
                    ),
                  ),

                  // Master switch
                  SwitchListTile(
                    title: const Text('开启平和模式'),
                    subtitle: Text(
                      '关闭需经过 ${PeaceConfig.unlockCooldownSeconds} 秒冷静确认；默认保留点赞、投币、三连、收藏、关注与完整浏览',
                      style: TextStyle(fontSize: 13, color: outline),
                    ),
                    secondary: const Icon(Icons.shield_outlined),
                    value: enabled,
                    onChanged: _onToggleMaster,
                  ),

                  Divider(
                    height: 16,
                    thickness: 1,
                    color: colorScheme.outlineVariant,
                  ),

                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(
                      '精细拦截范围',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                  ),

                  // Granular category switches
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: enabled ? 1.0 : 0.45,
                    child: Column(
                      mainAxisSize: .min,
                      children: PeaceCategory.values.map((category) {
                        final flag = policy.categoryFlag(category).value;
                        return SwitchListTile(
                          title: Text(category.title),
                          subtitle: Text(
                            category.subtitle,
                            style: TextStyle(fontSize: 13, color: outline),
                          ),
                          value: flag,
                          onChanged: enabled
                              ? (val) =>
                                    policy.setCategoryEnabled(category, val)
                              : null,
                        );
                      }).toList(),
                    ),
                  ),

                  Divider(
                    height: 24,
                    thickness: 1,
                    color: colorScheme.outlineVariant,
                  ),

                  // In-memory blocked request diagnostics
                  ListTile(
                    leading: const Icon(Icons.history_outlined),
                    title: Text('本次运行拦截记录 (${logs.length})'),
                    subtitle: Text(
                      '仅保存在内存中，退出应用后自动清空，不写入本地文件',
                      style: TextStyle(fontSize: 13, color: outline),
                    ),
                    trailing: logs.isNotEmpty
                        ? TextButton(
                            onPressed: () {
                              policy.clearBlockedLogs();
                              SmartDialog.showToast('已清空本次拦截记录');
                            },
                            child: const Text('清空'),
                          )
                        : null,
                  ),

                  if (logs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Text(
                        '暂无拦截记录',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: outline,
                        ),
                      ),
                    )
                  else
                    ...logs.take(30).map(
                      (item) => ListTile(
                        dense: true,
                        leading: Text(
                          _formatTimestamp(item.timestamp),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: outline,
                          ),
                        ),
                        title: Text(
                          item.reason,
                          style: theme.textTheme.bodyMedium,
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
                    ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
