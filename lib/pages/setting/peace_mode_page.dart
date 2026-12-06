import 'dart:async';

import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

enum _NonPeaceDurationOption {
  minutes15('临时 15 分钟（推荐）', Duration(minutes: 15), false),
  minutes30('临时 30 分钟', Duration(minutes: 30), false),
  untilRestart('本次运行有效（重启 App 自动恢复平和）', null, true),
  manual('手动切回（不自动恢复）', null, false);

  const _NonPeaceDurationOption(this.label, this.duration, this.revertOnRestart);

  final String label;
  final Duration? duration;
  final bool revertOnRestart;
}

/// PiliPeace 平和模式设置页（深藏于 设置 → 隐私设置）。
///
/// - 切回平和模式：一键即刻生效；
/// - 切换为非平和模式：必须通过风险警告、选择自动回弹策略并等待 10 秒冷静期倒计时；
/// - 提供细分能力子开关与本次运行内存拦截诊断日志。
class PeaceModePage extends StatefulWidget {
  const PeaceModePage({super.key});

  @override
  State<PeaceModePage> createState() => _PeaceModePageState();
}

class _PeaceModePageState extends State<PeaceModePage> {
  Timer? _countdownTicker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void dispose() {
    _countdownTicker?.cancel();
    super.dispose();
  }

  void _syncTicker() {
    final needTicker =
        !ReadOnlyPolicy.isPeaceMode &&
        ReadOnlyPolicy.remainingNonPeaceDuration != null;
    if (needTicker) {
      _countdownTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        ReadOnlyPolicy.checkAutoRevert();
        if (ReadOnlyPolicy.isPeaceMode ||
            ReadOnlyPolicy.remainingNonPeaceDuration == null) {
          _countdownTicker?.cancel();
          _countdownTicker = null;
        }
        setState(() {});
      });
    } else {
      _countdownTicker?.cancel();
      _countdownTicker = null;
    }
  }

  Future<void> _handleTogglePeaceMode(BuildContext context, bool target) async {
    if (target) {
      ReadOnlyPolicy.setPeaceMode(true);
      _syncTicker();
      SmartDialog.showToast('已切换回 PiliPeace 平和模式');
      return;
    }

    final chosen = await showDialog<_NonPeaceDurationOption>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _UnlockCooldownDialog(),
    );
    if (chosen != null) {
      ReadOnlyPolicy.setNonPeaceMode(
        duration: chosen.duration,
        revertOnRestart: chosen.revertOnRestart,
      );
      _syncTicker();
      final suffix = switch (chosen) {
        _NonPeaceDurationOption.minutes15 => '，15 分钟后将自动恢复平和模式',
        _NonPeaceDurationOption.minutes30 => '，30 分钟后将自动恢复平和模式',
        _NonPeaceDurationOption.untilRestart => '，下次重启应用后将自动恢复平和模式',
        _NonPeaceDurationOption.manual => '，请使用完毕后手动切回',
      };
      SmartDialog.showToast('已切换为非平和模式$suffix');
    }
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _nonPeaceStatusText() {
    final resumeAt = ReadOnlyPolicy.peaceResumeAtMsRx.value;
    if (resumeAt == ReadOnlyPolicy.resumeOnRestart) {
      return '当前：非平和模式（下次重启应用后自动恢复平和模式）。';
    }
    final remaining = ReadOnlyPolicy.remainingNonPeaceDuration;
    if (remaining != null) {
      final secs = remaining.inSeconds;
      if (secs < 60) {
        return '当前：非平和模式（约 ${secs.clamp(1, 59)} 秒后自动恢复平和模式）。';
      }
      final mins = (secs / 60).ceil().clamp(1, 999);
      return '当前：非平和模式（约 $mins 分钟后自动恢复平和模式）。';
    }
    return '当前：非平和模式（完整原版社交输出功能已开放）。';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outline = theme.colorScheme.outline;

    return Scaffold(
      appBar: AppBar(
        title: const Text('PiliPeace 平和模式'),
      ),
      body: Obx(() {
        ReadOnlyPolicy.checkAutoRevert();
        final peaceOn = ReadOnlyPolicy.peaceModeRx.value;
        final logs = ReadOnlyPolicy.blockedLogs;

        return ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewPaddingOf(context).bottom + 32,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Card(
                elevation: 0,
                color: peaceOn
                    ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
                    : theme.colorScheme.errorContainer.withValues(alpha: 0.45),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Icon(
                        peaceOn
                            ? Icons.shield_outlined
                            : Icons.warning_amber_rounded,
                        color: peaceOn
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          peaceOn
                              ? '当前：平和模式（界面隐藏与底层网络拦截双重保护生效中）'
                              : _nonPeaceStatusText(),
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SwitchListTile(
              value: peaceOn,
              onChanged: (v) => _handleTogglePeaceMode(context, v),
              secondary: const Icon(Icons.verified_user_outlined),
              title: const Text('平和模式（只读保护）'),
              subtitle: Text(
                peaceOn
                    ? '切换为非平和模式前需经过警告与 ${ReadOnlyPolicy.unlockCooldownSeconds} 秒冷静期倒计时'
                    : '点击可立即切回平和模式',
                style: TextStyle(color: outline, fontSize: 13),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                '平和模式细分偏好（仅在平和模式下生效）',
                style: theme.textTheme.labelMedium?.copyWith(color: outline),
              ),
            ),
            SwitchListTile(
              value: ReadOnlyPolicy.allowFollowRx.value,
              onChanged: peaceOn ? ReadOnlyPolicy.setAllowFollow : null,
              secondary: const Icon(Icons.person_add_alt_1_outlined),
              title: const Text('允许关注 / 取关与特别关注'),
              subtitle: Text(
                '保留订阅 UP 主能力（拉黑与移除粉丝始终可用）',
                style: TextStyle(color: outline, fontSize: 13),
              ),
            ),
            SwitchListTile(
              value: ReadOnlyPolicy.allowLikeAndCoinRx.value,
              onChanged: peaceOn ? ReadOnlyPolicy.setAllowLikeAndCoin : null,
              secondary: const Icon(Icons.thumb_up_outlined),
              title: const Text('允许点赞 / 点踩 / 三连 / 投币'),
              subtitle: Text(
                '关闭后将一并拦截视频、动态、评论与直播点赞三连',
                style: TextStyle(color: outline, fontSize: 13),
              ),
            ),
            SwitchListTile(
              value: ReadOnlyPolicy.allowVoteRx.value,
              onChanged: peaceOn ? ReadOnlyPolicy.setAllowVote : null,
              secondary: const Icon(Icons.how_to_vote_outlined),
              title: const Text('允许参与投票'),
              subtitle: Text(
                '仅允许参与已有投票，发起与修改投票始终拦截',
                style: TextStyle(color: outline, fontSize: 13),
              ),
            ),
            SwitchListTile(
              value: ReadOnlyPolicy.allowReadOnlyWhisperRx.value,
              onChanged:
                  peaceOn ? ReadOnlyPolicy.setAllowReadOnlyWhisper : null,
              secondary: const Icon(Icons.mail_outline),
              title: const Text('允许只读查看私信'),
              subtitle: Text(
                '保留首页消息入口，聊天页隐藏输入栏并拦截发送/举报（保留撤回自己消息）',
                style: TextStyle(color: outline, fontSize: 13),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('当前保护范围一览'),
              subtitle: Text(
                '点击查看当前生效的保留项与拦截规则组',
                style: TextStyle(color: outline, fontSize: 13),
              ),
              trailing: Icon(Icons.arrow_forward, size: 16, color: outline),
              onTap: () => showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('PiliPeace 保护范围'),
                  content: SingleChildScrollView(
                    child: Text(ReadOnlyPolicy.buildProtectionSummary()),
                  ),
                  actions: [
                    TextButton(
                      onPressed: Get.back,
                      child: const Text('知道了'),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '本次运行拦截记录（${logs.length} 条，仅存内存）',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: outline,
                      ),
                    ),
                  ),
                  if (logs.isNotEmpty)
                    const TextButton(
                      onPressed: ReadOnlyPolicy.clearBlockedLogs,
                      child: Text('清空'),
                    ),
                ],
              ),
            ),
            if (logs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Text(
                  '本次启动尚未触发底层拦截。',
                  style: TextStyle(color: outline, fontSize: 13),
                ),
              )
            else
              for (final item in logs)
                ListTile(
                  dense: true,
                  title: Text(
                    '${item.method} ${item.path}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    '${_formatTime(item.time)} · ${item.ruleLabel}',
                    style: TextStyle(color: outline, fontSize: 12),
                  ),
                ),
          ],
        );
      }),
    );
  }
}

class _UnlockCooldownDialog extends StatefulWidget {
  const _UnlockCooldownDialog();

  @override
  State<_UnlockCooldownDialog> createState() => _UnlockCooldownDialogState();
}

class _UnlockCooldownDialogState extends State<_UnlockCooldownDialog> {
  int _remaining = ReadOnlyPolicy.unlockCooldownSeconds;
  _NonPeaceDurationOption _selected = _NonPeaceDurationOption.minutes15;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remaining <= 1) {
        timer.cancel();
        setState(() => _remaining = 0);
      } else {
        setState(() => _remaining--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canConfirm = _remaining == 0;
    return AlertDialog(
      icon: Icon(
        Icons.warning_amber_rounded,
        color: theme.colorScheme.error,
        size: 32,
      ),
      title: const Text('确认切换为非平和模式？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '切换为非平和模式后，应用将重新开放发表评论、发送弹幕、发送私信、发布/转发动态、系统分享与举报等全部社交输出功能。',
            ),
            const SizedBox(height: 12),
            Text(
              '选择自动恢复平和模式的方式：',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 6),
            for (final option in _NonPeaceDurationOption.values)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _selected = option),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        _selected == option
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 20,
                        color: _selected == option
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outline,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          option.label,
                          style: const TextStyle(fontSize: 13.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('保持平和模式'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed:
              canConfirm ? () => Navigator.of(context).pop(_selected) : null,
          child: Text(
            canConfirm ? '确认切换为非平和模式' : '请冷静思考 (${_remaining}s)',
          ),
        ),
      ],
    );
  }
}
