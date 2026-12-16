import 'dart:async';

import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/peace/peace_config.dart';
import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// Displays a calm-down confirmation dialog matching PiliPlus's native
/// Material 3 AlertDialog style before temporarily disabling Peace Mode.
Future<bool> showPeaceUnlockDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _PeaceUnlockDialog(),
  );
  return result ?? false;
}

class _PeaceUnlockDialog extends StatefulWidget {
  const _PeaceUnlockDialog();

  @override
  State<_PeaceUnlockDialog> createState() => _PeaceUnlockDialogState();
}

class _PeaceUnlockDialogState extends State<_PeaceUnlockDialog> {
  int _remaining = PeaceConfig.unlockCooldownSeconds;
  PeaceAutoRevertDuration _selectedDuration = PeaceAutoRevertDuration.min15;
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
    final colorScheme = theme.colorScheme;
    final canConfirm = _remaining == 0;

    return AlertDialog(
      constraints: Style.dialogFixedConstraints,
      title: const Text('临时关闭平和模式'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Text(
              '关闭后将暂时恢复评论、弹幕、动态、私信发送与分享等功能。请先冷静确认是否确有需要：',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '自动恢复方式',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            RadioGroup<PeaceAutoRevertDuration>(
              groupValue: _selectedDuration,
              onChanged: (value) {
                if (value != null) {
                  setState(() => _selectedDuration = value);
                }
              },
              child: Column(
                mainAxisSize: .min,
                children: PeaceAutoRevertDuration.values
                    .map(
                      (mode) => RadioListTile<PeaceAutoRevertDuration>(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          mode.label,
                          style: theme.textTheme.bodyMedium,
                        ),
                        value: mode,
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(result: false),
          child: Text(
            '保持平和',
            style: TextStyle(color: colorScheme.outline),
          ),
        ),
        TextButton(
          onPressed: canConfirm
              ? () {
                  PeacePolicy.instance.unlockTemporarily(
                    _selectedDuration,
                    showToast: true,
                  );
                  Get.back(result: true);
                }
              : null,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Text(
              canConfirm ? '确认关闭' : '请冷静 (${_remaining}s)',
              key: ValueKey(_remaining),
            ),
          ),
        ),
      ],
    );
  }
}
