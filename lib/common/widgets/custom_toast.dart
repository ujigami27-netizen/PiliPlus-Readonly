import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/peace/peace_theme.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

class CustomToast extends StatelessWidget {
  const CustomToast(this.msg, {super.key});

  final String msg;

  static double toastOpacity = Pref.defaultToastOp;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return ViewSafeArea.bottom(
      minBottom: 30,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: PeaceTheme.spaceLg,
          vertical: PeaceTheme.spaceMd,
        ),
        decoration: BoxDecoration(
          color: colorScheme.inverseSurface.withValues(alpha: toastOpacity),
          borderRadius: PeaceTheme.menuBorderRadius,
        ),
        child: Text(
          msg,
          style: TextStyle(
            fontSize: 13.5,
            color: colorScheme.onInverseSurface,
          ),
        ),
      ),
    );
  }
}

class LoadingWidget extends StatelessWidget {
  const LoadingWidget(this.msg, {super.key});

  /// loading msg
  final String msg;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final onSurfaceVariant = colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHigh,
        borderRadius: PeaceTheme.cardBorderRadius,
      ),
      child: Column(
        spacing: PeaceTheme.spaceLg,
        mainAxisSize: .min,
        children: [
          CircularProgressIndicator(
            strokeWidth: 3,
            valueColor: AlwaysStoppedAnimation(colorScheme.primary),
          ),
          Text(msg, style: TextStyle(color: onSurfaceVariant)),
        ],
      ),
    );
  }
}

class NotifyWarning extends StatelessWidget {
  const NotifyWarning(this.msg, {super.key});

  final String msg;

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: PeaceTheme.menuBorderRadius,
        color: colorScheme.surfaceContainerHigh,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Column(
        spacing: PeaceTheme.spaceXs,
        mainAxisSize: .min,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 22,
            color: colorScheme.error,
          ),
          Text(msg, style: TextStyle(color: colorScheme.onSurface)),
        ],
      ),
    );
  }
}
