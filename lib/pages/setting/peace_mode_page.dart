import 'dart:async';

import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

enum _NonPeaceDurationOption {
  minutes15('临时 15 分钟', '到期自动恢复平和', Duration(minutes: 15), false, true),
  minutes30('临时 30 分钟', '到期自动恢复平和', Duration(minutes: 30), false, false),
  untilRestart('仅本次运行', '下次重启应用后自动恢复', null, true, false),
  manual('手动切回', '不自动恢复，用完请手动关闭', null, false, false);

  const _NonPeaceDurationOption(
    this.label,
    this.subtitle,
    this.duration,
    this.revertOnRestart,
    this.recommended,
  );

  final String label;
  final String subtitle;
  final Duration? duration;
  final bool revertOnRestart;
  final bool recommended;
}

/// PiliPeace 平和模式设置页（位于 设置 → 隐私设置 / 关于页）。
///
/// 采用统一 Material 3 分组卡片与静谧视觉层次：
/// - 切回平和模式：一键即刻生效；
/// - 切换为非平和模式：需经风险说明、选择自动回弹策略并完成 10 秒冷静期倒计时；
/// - 提供细分能力开关、结构化保护范围面板与内存拦截诊断记录。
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

  String? _remainingBadgeText() {
    final resumeAt = ReadOnlyPolicy.peaceResumeAtMsRx.value;
    if (resumeAt == ReadOnlyPolicy.resumeOnRestart) {
      return '重启后自动恢复';
    }
    final remaining = ReadOnlyPolicy.remainingNonPeaceDuration;
    if (remaining != null) {
      final secs = remaining.inSeconds;
      if (secs < 60) {
        return '剩余 ${secs.clamp(1, 59)} 秒恢复';
      }
      final mins = (secs / 60).ceil().clamp(1, 999);
      return '约 $mins 分钟后恢复';
    }
    return null;
  }

  void _showProtectionSheet(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final peaceOn = ReadOnlyPolicy.isPeaceMode;

    final retainedItems = <String>[
      '观看视频 / 直播 / 番剧',
      '搜索与观看历史',
      '稍后再看与收藏',
      if (ReadOnlyPolicy.allowFollowRx.value) '关注 / 取关与特别关注',
      '拉黑 / 移除粉丝与屏蔽词',
      if (ReadOnlyPolicy.allowLikeAndCoinRx.value) '点赞 / 点踩 / 三连 / 投币',
      if (ReadOnlyPolicy.allowVoteRx.value) '参与已有投票',
      if (ReadOnlyPolicy.allowReadOnlyWhisperRx.value) '只读查看私信与动态',
      '删自己评论 / 动态 / 短评',
      '撤回自己私信 / 弹幕',
      '取消置顶与收紧隐私',
    ];

    final blockedItems = <String>[
      ...ReadOnlyPolicy.ruleGroups.where((g) => g.enabled).map((g) => g.label),
      ReadOnlyPolicy.commentTopRule.label,
      if (!ReadOnlyPolicy.allowFollowRx.value)
        ReadOnlyPolicy.followWriteRule.label,
      if (!ReadOnlyPolicy.allowLikeAndCoinRx.value)
        ReadOnlyPolicy.likeAndCoinRule.label,
      if (!ReadOnlyPolicy.allowVoteRx.value) ReadOnlyPolicy.voteDoRule.label,
      '上游官方更新通道（已切至 PiliPeace 独立更新源）',
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (_, scrollController) => ListView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(
            20,
            4,
            20,
            MediaQuery.viewPaddingOf(sheetCtx).bottom + 24,
          ),
          children: [
            Row(
              children: [
                Text(
                  '保护范围一览',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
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
                    ReadOnlyPolicy.policyVersion,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              peaceOn
                  ? '仅防误触导致对外新信息输出、公开社交痕迹或隐私泄露，绝不阻拦删除、撤回、降曝光等止损能力。'
                  : '当前处于非平和模式，全部原版社交输出功能已开放；可随时一键切回保护。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              '安心保留',
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in retainedItems)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      item,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onPrimaryContainer,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 22),
            Text(
              peaceOn ? '当前已隐藏并拦截' : '开启平和模式后将拦截',
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < blockedItems.length; i++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.block_rounded,
                              size: 15,
                              color: scheme.error.withValues(alpha: 0.85),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              blockedItems[i],
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (i != blockedItems.length - 1)
                      Divider(
                        height: 1,
                        indent: 39,
                        endIndent: 14,
                        color: scheme.outlineVariant.withValues(alpha: 0.35),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(ThemeData theme, String title, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ),
          ?trailing,
        ],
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
    final subTitleStyle = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 12.5,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('平和模式'),
      ),
      body: Obx(() {
        ReadOnlyPolicy.checkAutoRevert();
        final peaceOn = ReadOnlyPolicy.peaceModeRx.value;
        final logs = ReadOnlyPolicy.blockedLogs;
        final badgeText = peaceOn ? null : _remainingBadgeText();

        return ListView(
          padding: EdgeInsets.only(
            top: 8,
            bottom: MediaQuery.viewPaddingOf(context).bottom + 36,
          ),
          children: [
            // 顶部状态横幅卡
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: peaceOn
                      ? scheme.primaryContainer.withValues(alpha: 0.55)
                      : scheme.errorContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: (peaceOn ? scheme.primary : scheme.error)
                        .withValues(alpha: 0.22),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: peaceOn
                                ? scheme.primary.withValues(alpha: 0.14)
                                : scheme.error.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            peaceOn
                                ? Icons.shield_rounded
                                : Icons.warning_amber_rounded,
                            size: 24,
                            color: peaceOn ? scheme.primary : scheme.error,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                peaceOn ? '平和模式保护中' : '非平和模式已开放',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: peaceOn
                                      ? scheme.onPrimaryContainer
                                      : scheme.onErrorContainer,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                peaceOn
                                    ? '界面隐藏与底层网络拦截双重生效'
                                    : '原版完整社交输出功能当前可用',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color:
                                      (peaceOn
                                              ? scheme.onPrimaryContainer
                                              : scheme.onErrorContainer)
                                          .withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (badgeText != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.timer_outlined,
                              size: 14,
                              color: scheme.error,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              badgeText,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // 主开关卡片
            _buildSectionHeader(theme, '保护模式'),
            _buildCardGroup(theme, [
              SwitchListTile(
                value: peaceOn,
                onChanged: (v) => _handleTogglePeaceMode(context, v),
                secondary: const Icon(Icons.verified_user_outlined),
                title: const Text('平和模式（只读保护）'),
                subtitle: Text(
                  peaceOn
                      ? '关闭前需经过警告与 ${ReadOnlyPolicy.unlockCooldownSeconds} 秒冷静期倒计时'
                      : '点击立即恢复平和模式保护',
                  style: subTitleStyle,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.policy_outlined),
                title: const Text('保护范围一览'),
                subtitle: Text(
                  '查看安心保留项与拦截规则组（${ReadOnlyPolicy.policyVersion}）',
                  style: subTitleStyle,
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onTap: () => _showProtectionSheet(context),
              ),
            ]),

            // 细分偏好卡片
            _buildSectionHeader(
              theme,
              peaceOn ? '细分偏好' : '细分偏好（仅在平和模式下生效）',
            ),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: peaceOn ? 1.0 : 0.55,
              child: _buildCardGroup(theme, [
                SwitchListTile(
                  value: ReadOnlyPolicy.allowFollowRx.value,
                  onChanged: peaceOn ? ReadOnlyPolicy.setAllowFollow : null,
                  secondary: const Icon(Icons.person_add_alt_1_outlined),
                  title: const Text('允许关注与特别关注'),
                  subtitle: Text(
                    '保留订阅 UP 主能力（拉黑与移除粉丝始终可用）',
                    style: subTitleStyle,
                  ),
                ),
                SwitchListTile(
                  value: ReadOnlyPolicy.allowLikeAndCoinRx.value,
                  onChanged: peaceOn
                      ? ReadOnlyPolicy.setAllowLikeAndCoin
                      : null,
                  secondary: const Icon(Icons.thumb_up_outlined),
                  title: const Text('允许点赞 / 点踩 / 三连 / 投币'),
                  subtitle: Text(
                    '关闭后将同步隐藏主要按钮并拦截全部互动写请求',
                    style: subTitleStyle,
                  ),
                ),
                SwitchListTile(
                  value: ReadOnlyPolicy.allowVoteRx.value,
                  onChanged: peaceOn ? ReadOnlyPolicy.setAllowVote : null,
                  secondary: const Icon(Icons.how_to_vote_outlined),
                  title: const Text('允许参与投票'),
                  subtitle: Text(
                    '仅允许参与已有投票，发起与修改投票始终拦截',
                    style: subTitleStyle,
                  ),
                ),
                SwitchListTile(
                  value: ReadOnlyPolicy.allowReadOnlyWhisperRx.value,
                  onChanged: peaceOn
                      ? ReadOnlyPolicy.setAllowReadOnlyWhisper
                      : null,
                  secondary: const Icon(Icons.mail_outline),
                  title: const Text('允许只读查看私信'),
                  subtitle: Text(
                    '保留消息入口，聊天页隐藏输入栏与举报（保留撤回自己消息）',
                    style: subTitleStyle,
                  ),
                ),
              ]),
            ),

            // 内存诊断记录卡片
            _buildSectionHeader(
              theme,
              '本次运行拦截记录（仅存内存）',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${logs.length} 条',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (logs.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: ReadOnlyPolicy.clearBlockedLogs,
                      child: const Text('清空'),
                    ),
                  ],
                ],
              ),
            ),
            if (logs.isEmpty)
              _buildCardGroup(theme, [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 20,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '本次启动尚未触发底层网络拦截，安静浏览中。',
                          style: subTitleStyle,
                        ),
                      ),
                    ],
                  ),
                ),
              ])
            else
              _buildCardGroup(theme, [
                for (final item in logs)
                  ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    title: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.errorContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            item.method,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onErrorContainer,
                              fontWeight: FontWeight.w700,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        '${_formatTime(item.time)} · ${item.ruleLabel}',
                        style: subTitleStyle.copyWith(fontSize: 12),
                      ),
                    ),
                  ),
              ]),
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
  static const int _totalSeconds = ReadOnlyPolicy.unlockCooldownSeconds;

  int _remaining = _totalSeconds;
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
    final scheme = theme.colorScheme;
    final canConfirm = _remaining == 0;
    final progress = (_totalSeconds - _remaining) / _totalSeconds;

    return AlertDialog(
      icon: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.warning_amber_rounded,
          color: scheme.error,
          size: 26,
        ),
      ),
      title: const Text('确认切换为非平和模式？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '切换后将重新开放发表评论、发送弹幕、发送私信、发布/转发动态、修改公开资料、分享与举报等社交输出功能。',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '自动恢复策略',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (final option in _NonPeaceDurationOption.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: _selected == option
                      ? scheme.secondaryContainer.withValues(alpha: 0.7)
                      : scheme.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: _selected == option
                          ? scheme.primary.withValues(alpha: 0.65)
                          : scheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => setState(() => _selected = option),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _selected == option
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 19,
                            color: _selected == option
                                ? scheme.primary
                                : scheme.outline,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      option.label,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    if (option.recommended) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.primary.withValues(
                                            alpha: 0.14,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          '推荐',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: scheme.primary,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  option.subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (!canConfirm) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('保持平和'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: scheme.error,
            foregroundColor: scheme.onError,
          ),
          onPressed: canConfirm
              ? () => Navigator.of(context).pop(_selected)
              : null,
          child: Text(
            canConfirm ? '确认切换' : '请冷静思考 (${_remaining}s)',
          ),
        ),
      ],
    );
  }
}
