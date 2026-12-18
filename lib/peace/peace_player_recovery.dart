import 'package:PiliPlus/peace/peace_player_error_mapper.dart';
import 'package:PiliPlus/peace/peace_theme.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

export 'package:PiliPlus/peace/peace_player_error_mapper.dart';

/// Isolated playback error interceptor & Material 3 recovery overlay for PiliPeace.
///
/// Keeps all raw `media_kit` / `mpv` error translation and recovery UI inside
/// `lib/peace/` so `lib/plugin/pl_player/controller.dart` only needs a minimal hook.
abstract final class PeacePlayerRecovery {
  static const String _dialogTag = 'peace_player_recovery_bar';
  static DateTime? _lastShownAt;

  /// Maps raw `media_kit` / `mpv` error text to a concise Chinese user message.
  static PeacePlayerErrorInfo mapErrorMessage(
    String rawError, {
    bool isSeek = false,
  }) =>
      mapPeacePlayerError(rawError, isSeek: isSeek);

  /// Shows a throttled, non-blocking Material 3 recovery bar with one-tap
  /// "切换软解重试" and "刷新视频流" actions.
  static void showRecoveryBar({
    required String rawError,
    required Future<void> Function() onSwitchSoftwareDecode,
    required Future<void>? Function() onRefreshStream,
    bool isSeek = false,
  }) {
    final now = DateTime.now();
    if (_lastShownAt != null &&
        now.difference(_lastShownAt!).inMilliseconds < 3000) {
      return;
    }
    _lastShownAt = now;

    if (kDebugMode) {
      debugPrint('[PiliPeace PlayerRecovery] raw error: $rawError');
    }

    final info = mapPeacePlayerError(rawError, isSeek: isSeek);

    SmartDialog.show(
      tag: _dialogTag,
      alignment: Alignment.bottomCenter,
      usePenetrate: true,
      clickMaskDismiss: false,
      maskColor: Colors.transparent,
      displayTime: const Duration(seconds: 6),
      builder: (context) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              PeaceTheme.spaceLg,
              0,
              PeaceTheme.spaceLg,
              PeaceTheme.spaceLg,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Material(
                color: colorScheme.surfaceContainerHigh,
                elevation: 3,
                shadowColor: Colors.transparent,
                borderRadius: PeaceTheme.cardBorderRadius,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: PeaceTheme.spaceLg,
                    vertical: PeaceTheme.spaceMd,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 20,
                            color: colorScheme.error,
                          ),
                          const SizedBox(width: PeaceTheme.spaceSm),
                          Expanded(
                            child: Text(
                              info.message,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface,
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            tooltip: '关闭',
                            onPressed: () =>
                                SmartDialog.dismiss(tag: _dialogTag),
                            icon: Icon(
                              Icons.close_rounded,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: PeaceTheme.spaceSm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () {
                              SmartDialog.dismiss(tag: _dialogTag);
                              onRefreshStream();
                            },
                            child: const Text('刷新视频流'),
                          ),
                          const SizedBox(width: PeaceTheme.spaceSm),
                          FilledButton.tonal(
                            onPressed: () {
                              SmartDialog.dismiss(tag: _dialogTag);
                              onSwitchSoftwareDecode();
                            },
                            child: const Text('切换软解重试'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
