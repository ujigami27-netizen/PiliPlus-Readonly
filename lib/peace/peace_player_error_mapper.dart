/// Semantic classification of `media_kit` / `mpv` playback errors.
enum PeacePlayerErrorKind {
  decoder,
  seek,
  network,
  unknown,
}

/// User-facing mapped playback error result (never exposes raw stacks/URLs).
class PeacePlayerErrorInfo {
  const PeacePlayerErrorInfo({
    required this.kind,
    required this.message,
  });

  final PeacePlayerErrorKind kind;
  final String message;
}

/// Maps raw `media_kit` / `mpv` error text to a concise Chinese user message.
/// Never returns raw English stack traces, URLs, or internal ffmpeg codes.
PeacePlayerErrorInfo mapPeacePlayerError(
  String rawError, {
  bool isSeek = false,
}) {
  final lower = rawError.toLowerCase();

  if (isSeek ||
      lower.contains('seek') ||
      lower.contains('cannot seek') ||
      lower.contains('error seeking')) {
    return const PeacePlayerErrorInfo(
      kind: PeacePlayerErrorKind.seek,
      message: '进度跳转异常，可刷新视频流或切换软解重试',
    );
  }

  if (lower.contains('could not open codec') ||
      lower.contains('mediacodec') ||
      lower.contains('hwdec') ||
      lower.contains('decoder') ||
      lower.contains('video output') ||
      lower.contains('surface')) {
    return const PeacePlayerErrorInfo(
      kind: PeacePlayerErrorKind.decoder,
      message: '硬件解码异常，画面可能卡顿，建议切换软解重试',
    );
  }

  if (lower.contains('ffurl_read') ||
      lower.contains('failed to open http') ||
      lower.contains('can not open external file http') ||
      lower.contains('tcp:') ||
      lower.contains('tls') ||
      lower.contains('timed out') ||
      lower.contains('connection') ||
      lower.contains('eof')) {
    return const PeacePlayerErrorInfo(
      kind: PeacePlayerErrorKind.network,
      message: '视频流连接中断，请尝试刷新视频流',
    );
  }

  return const PeacePlayerErrorInfo(
    kind: PeacePlayerErrorKind.unknown,
    message: '播放出现异常，可尝试刷新视频流或切换软解',
  );
}
