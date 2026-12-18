import 'package:material_ui/material_ui.dart';

/// PiliPeace independent fork identity, branding, and update configuration.
///
/// Keeping all fork-specific constants isolated here minimizes merge conflicts
/// when syncing with upstream `bggRGjQaUbCoE/PiliPlus`.
abstract final class PeaceConfig {
  static const String appName = 'PiliPeace';
  static const String appTagline = '平和只读的 B 站第三方客户端';

  /// Independent fork repository and release channel (decoupled from upstream).
  static const String repoOwner = 'ujigami27-netizen';
  static const String repoName = 'PiliPlus-Readonly';
  static const String sourceCodeUrl = 'https://github.com/$repoOwner/$repoName';
  static const String latestReleaseApi =
      'https://api.github.com/repos/$repoOwner/$repoName/releases';

  /// Upstream attribution URL.
  static const String upstreamSourceCodeUrl =
      'https://github.com/bggRGjQaUbCoE/PiliPlus';

  /// Classic Bilibili Pink (static brand color, no Monet dynamic tinting).
  static const Color brandPink = Color(0xFFFB7299);
  static const Color darkIconSurface = Color(0xFF1C1B1F);

  /// Permanently disables Monet dynamic color while keeping analyzer clean.
  static bool get allowDynamicColor => false;

  /// Calm-down countdown before temporarily disabling Peace Mode.
  static const int unlockCooldownSeconds = 10;

  /// Maximum in-memory blocked request records kept for diagnostics.
  static const int maxBlockedLogEntries = 100;
}
