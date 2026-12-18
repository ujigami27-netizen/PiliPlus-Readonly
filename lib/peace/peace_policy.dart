import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/im/interfaces/v1.pb.dart'
    show ReqSendMsg;
import 'package:PiliPlus/grpc/bilibili/im/type.pb.dart' show MsgType;
import 'package:PiliPlus/peace/peace_config.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:archive/archive.dart' show GZipDecoder;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// Granular categories controlled by PiliPeace Read-Only (Peace) Mode.
enum PeaceCategory {
  comments(
    key: 'peace_block_comments',
    title: '屏蔽评论发布与置顶',
    subtitle: '隐藏发评/回复/置顶入口，拦截发评、置顶、点踩（保留看评论、点赞、删评与取消置顶）',
    blockedToast: '平和模式已拦截评论写入操作',
  ),
  danmakuAndLiveChat(
    key: 'peace_block_danmaku_live',
    title: '屏蔽弹幕与直播发言',
    subtitle: '隐藏发弹幕、@TA 与直播发言栏，拦截发送（保留看弹幕、屏蔽词、点赞与撤回自己弹幕）',
    blockedToast: '平和模式已拦截弹幕或直播发言',
  ),
  dynamics(
    key: 'peace_block_dynamics',
    title: '屏蔽动态发布与转发',
    subtitle: '隐藏发动态/转发/编辑/置顶入口，拦截图文上传与发投票（保留浏览、点赞、参与投票及删动态/收紧可见范围）',
    blockedToast: '平和模式已拦截动态写入操作',
  ),
  pgcReview(
    key: 'peace_block_pgc_review',
    title: '屏蔽番剧短评发布',
    subtitle: '隐藏番剧/影视短评撰写入口，拦截发布/修改/点踩（保留阅读、点赞与删除自己短评）',
    blockedToast: '平和模式已拦截短评写入操作',
  ),
  directMessages(
    key: 'peace_block_dm_send',
    title: '私信仅限只读',
    subtitle: '隐藏私信输入栏并拦截发送/转发，保留聊天记录查看与撤回自己已发私信',
    blockedToast: '平和模式：私信当前为只读状态',
  ),
  sharing(
    key: 'peace_block_share',
    title: '屏蔽站内与系统分享',
    subtitle: '隐藏各页与图片分享按钮并拦截系统/私信分享（保留复制链接、外部打开与本地保存）',
    blockedToast: '平和模式已屏蔽分享功能',
  ),
  reportAndConflict(
    key: 'peace_block_report_conflict',
    title: '屏蔽举报与点踩冲突',
    subtitle: '拦截各类举报与踩视频（保留关注/取关/特别关注及拉黑、取消拉黑、移粉等静默个人边界管理）',
    blockedToast: '平和模式已拦截举报或冲突操作',
  ),
  profileAndPrivacy(
    key: 'peace_block_profile_privacy',
    title: '保护公开资料与空间隐私',
    subtitle: '拦截修改头像/昵称/签名/性别/生日，空间隐私仅允许关闭公开以防误触暴露',
    blockedToast: '平和模式已拦截公开资料或隐私公开操作',
  );

  const PeaceCategory({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.blockedToast,
  });

  final String key;
  final String title;
  final String subtitle;
  final String blockedToast;
}

/// Auto-revert policy when the user temporarily unlocks Peace Mode.
enum PeaceAutoRevertDuration {
  min15('15 分钟后自动恢复（推荐）', Duration(minutes: 15)),
  min30('30 分钟后自动恢复', Duration(minutes: 30)),
  untilRestart('重启应用后自动恢复', null),
  manual('仅手动恢复', null);

  const PeaceAutoRevertDuration(this.label, this.duration);

  final String label;
  final Duration? duration;
}

/// Result of evaluating an outgoing HTTP or gRPC request against [PeacePolicy].
class PeaceDecision {
  const PeaceDecision.allow()
    : blocked = false,
      category = null,
      reason = '';

  const PeaceDecision.block({
    required PeaceCategory this.category,
    required this.reason,
  }) : blocked = true;

  final bool blocked;
  final PeaceCategory? category;
  final String reason;
}

/// In-memory diagnostic entry for a blocked write request or UI action.
class PeaceBlockRecord {
  const PeaceBlockRecord({
    required this.timestamp,
    required this.category,
    required this.method,
    required this.endpoint,
    required this.reason,
  });

  final DateTime timestamp;
  final PeaceCategory category;
  final String method;
  final String endpoint;
  final String reason;
}

/// Centralized, reactive, lossless runtime gate for PiliPeace.
///
/// Design principles:
/// 1. Default-safe: Peace Mode and all 8 write-blocking categories default to ON.
/// 2. Rational boundary: blocks new external output, public traces, and accidental
///    privacy exposure while preserving stop-loss actions (delete own comment/dynamic/
///    short review, recall own danmaku/DM, unpin, tighten privacy) and silent personal
///    boundaries (block/unblock/remove fan, keyword shield, feed dislike).
/// 3. Dual-layer defense: UI entry points check [isBlocked] (pure read, safe inside
///    [Obx] build) / [guardUi], while [PeaceInterceptor] enforces [evaluateRequest]
///    on every HTTP & gRPC call.
/// 4. Memory-only temporary unlock (except explicit [PeaceAutoRevertDuration.manual]):
///    temporary unlocks expire automatically on timer or app restart.
/// 5. Zero disk persistence for blocked logs to protect privacy.
class PeacePolicy {
  PeacePolicy._internal();

  static final PeacePolicy instance = PeacePolicy._internal();

  static const String _manualUnlockKey = 'peace_manual_unlocked';

  /// IM message type for recalling own sent message (stop-loss, allowed).
  static final int _imDrawBackMsgType = MsgType.EN_MSG_TYPE_DRAW_BACK.value;

  bool _initialized = false;
  bool _storageEnabled = true;

  /// Master Peace Mode state (true = read-only protection active).
  final RxBool isPeaceEnabled = true.obs;

  /// Reactive category toggles (all default true).
  final Map<PeaceCategory, RxBool> _categoryFlags = {
    for (final c in PeaceCategory.values) c: true.obs,
  };

  /// In-memory temporary unlock metadata.
  final Rx<DateTime?> unlockExpiresAt = Rx<DateTime?>(null);
  final Rx<PeaceAutoRevertDuration> activeUnlockMode =
      PeaceAutoRevertDuration.min15.obs;
  Timer? _revertTimer;

  String? _lastToastMsg;
  DateTime? _lastToastAt;

  /// Displays a Peace Mode toast with 600ms deduplication so dual-layer
  /// guards never flash duplicate notifications for the same action.
  void showPeaceToast(String message) {
    final now = DateTime.now();
    if (_lastToastMsg == message &&
        _lastToastAt != null &&
        now.difference(_lastToastAt!).inMilliseconds < 600) {
      return;
    }
    _lastToastMsg = message;
    _lastToastAt = now;
    SmartDialog.showToast(message);
  }

  /// In-memory diagnostic log (newest first, capped at [PeaceConfig.maxBlockedLogEntries]).
  final RxList<PeaceBlockRecord> blockedLogs = <PeaceBlockRecord>[].obs;

  /// Exact normalized path -> category map for HTTP & gRPC write endpoints.
  ///
  /// Stop-loss / exposure-reduction endpoints intentionally ALLOWED:
  /// - `/x/v2/reply/del` (delete own comment)
  /// - `/x/dm/recall` (recall own danmaku)
  /// - `/x/dynamic/feed/operate/remove` (delete own dynamic)
  /// - `/x/dynamic/feed/space/rm_top` (unpin dynamic)
  /// - `/x/dynamic/feed/dyn/private_pub_setting` (change dynamic visibility)
  /// - `/pgc/review/short/del` (delete own PGC short review)
  /// - `/x/relation/modify` (follow/unfollow/block/unblock/remove fan)
  ///
  /// Context-aware endpoints evaluated separately below:
  /// - `/x/v2/reply/top` (allow `action == 0` unpin; block pin)
  /// - `/bilibili.im.interface.v1.ImInterface/SendMsg` &
  ///   `/web_im/v1/web_im/send_msg` (allow `msgType == 5` drawback; block send)
  static const Map<String, PeaceCategory> _exactPathRules = {
    // 1. Comments (HTTP)
    '/x/v2/reply/add': PeaceCategory.comments,
    '/x/v2/reply/hate': PeaceCategory.comments,
    '/x/v2/reply/subject/modify': PeaceCategory.comments,

    // 2. Video Danmaku & Live Chat (HTTP)
    '/x/v2/dm/post': PeaceCategory.danmakuAndLiveChat,
    '/x/v2/dm/edit/state': PeaceCategory.danmakuAndLiveChat,
    '/msg/send': PeaceCategory.danmakuAndLiveChat,
    '/liveact/user_silent': PeaceCategory.danmakuAndLiveChat,

    // 3. Dynamics & Opus publishing / editing / pinning / media upload (HTTP)
    '/x/dynamic/feed/create/dyn': PeaceCategory.dynamics,
    '/dynamic_svr/v1/dynamic_svr/create': PeaceCategory.dynamics,
    '/x/dynamic/feed/edit/dyn': PeaceCategory.dynamics,
    '/x/dynamic/feed/space/set_top': PeaceCategory.dynamics,
    '/x/dynamic/feed/draw/upload_bfs': PeaceCategory.dynamics,
    '/x/upload/web/image': PeaceCategory.dynamics,
    '/x/vote/create': PeaceCategory.dynamics,
    '/x/vote/update': PeaceCategory.dynamics,
    '/x/new-reserve/up/reserve/create': PeaceCategory.dynamics,
    '/x/new-reserve/up/reserve/update': PeaceCategory.dynamics,
    '/x/note/add': PeaceCategory.dynamics,

    // 4. PGC / Bangumi Short Reviews (HTTP)
    '/pgc/review/short/post': PeaceCategory.pgcReview,
    '/pgc/review/short/modify': PeaceCategory.pgcReview,
    '/pgc/review/action/dislike': PeaceCategory.pgcReview,

    // 5. Share-to-DM (gRPC)
    '/bilibili.im.interface.v1.ImInterface/ShareList': PeaceCategory.sharing,

    // 6. Reports & Negative / Conflict Actions (HTTP)
    '/x/v2/reply/report': PeaceCategory.reportAndConflict,
    '/x/dm/report/add': PeaceCategory.reportAndConflict,
    '/x/dynamic/feed/dynamic_report/add': PeaceCategory.reportAndConflict,
    '/x/bplus/im/report/add': PeaceCategory.reportAndConflict,
    '/ajax/report/add': PeaceCategory.reportAndConflict,
    '/xlive/web-ucenter/v1/dMReport/Report': PeaceCategory.reportAndConflict,
    '/av/v1/SuperChat/report': PeaceCategory.reportAndConflict,
    '/xlive/app-interface/v2/index/feedback': PeaceCategory.reportAndConflict,
    '/x/v2/view/dislike': PeaceCategory.reportAndConflict,

    // 7. Public Profile Writes (HTTP)
    '/x/member/web/face/update': PeaceCategory.profileAndPrivacy,
    '/x/member/app/uname/update': PeaceCategory.profileAndPrivacy,
    '/x/member/app/sign/update': PeaceCategory.profileAndPrivacy,
    '/x/member/app/sex/update': PeaceCategory.profileAndPrivacy,
    '/x/member/app/birthday/update': PeaceCategory.profileAndPrivacy,
  };

  /// Initializes persisted toggles from [GStorage.setting]. Safe to call multiple times.
  void init() {
    if (_initialized) return;
    _initialized = true;
    _storageEnabled = true;
    try {
      final box = GStorage.setting;
      for (final category in PeaceCategory.values) {
        final saved = box.get(category.key, defaultValue: true);
        _categoryFlags[category]!.value = saved is bool ? saved : true;
      }
      final manualUnlocked = box.get(_manualUnlockKey, defaultValue: false);
      if (manualUnlocked == true) {
        isPeaceEnabled.value = false;
        activeUnlockMode.value = PeaceAutoRevertDuration.manual;
      } else {
        isPeaceEnabled.value = true;
      }
    } catch (_) {
      // Fallback safely to full Peace Mode if Hive isn't open (e.g., unit tests).
      _storageEnabled = false;
      isPeaceEnabled.value = true;
      for (final category in PeaceCategory.values) {
        _categoryFlags[category]!.value = true;
      }
    }
  }

  /// Resets in-memory state for deterministic unit tests without Hive.
  @visibleForTesting
  void resetForTest({bool peaceEnabled = true}) {
    _revertTimer?.cancel();
    _revertTimer = null;
    _initialized = true;
    _storageEnabled = false;
    isPeaceEnabled.value = peaceEnabled;
    unlockExpiresAt.value = null;
    activeUnlockMode.value = PeaceAutoRevertDuration.min15;
    blockedLogs.clear();
    for (final category in PeaceCategory.values) {
      _categoryFlags[category]!.value = true;
    }
  }

  RxBool categoryFlag(PeaceCategory category) {
    if (!_initialized) init();
    return _categoryFlags[category]!;
  }

  /// Whether [category] is currently blocked.
  ///
  /// Pure reactive read — NEVER mutates [RxBool] during widget build (safe inside [Obx]).
  /// Timed auto-revert is enforced by [_revertTimer], app lifecycle resume, [guardUi],
  /// and [evaluateRequest].
  bool isBlocked(PeaceCategory category) {
    if (!_initialized) init();
    final master = isPeaceEnabled.value;
    final flag = _categoryFlags[category]!.value;
    return master && flag;
  }

  /// Toggles an individual category flag and persists it.
  void setCategoryEnabled(PeaceCategory category, bool enabled) {
    if (!_initialized) init();
    _categoryFlags[category]!.value = enabled;
    if (_storageEnabled) {
      try {
        GStorage.setting.put(category.key, enabled);
      } catch (_) {}
    }
  }

  /// Re-enables Peace Mode immediately and cancels any active unlock timer.
  void enablePeaceMode({bool showToast = false}) {
    if (!_initialized) init();
    _revertTimer?.cancel();
    _revertTimer = null;
    unlockExpiresAt.value = null;
    isPeaceEnabled.value = true;
    if (_storageEnabled) {
      try {
        GStorage.setting.put(_manualUnlockKey, false);
      } catch (_) {}
    }
    if (showToast) {
      SmartDialog.showToast('已恢复 PiliPeace 平和模式');
    }
  }

  /// Temporarily unlocks Peace Mode with the chosen auto-revert duration.
  void unlockTemporarily(
    PeaceAutoRevertDuration mode, {
    DateTime? now,
    bool showToast = false,
  }) {
    if (!_initialized) init();
    _revertTimer?.cancel();
    _revertTimer = null;
    activeUnlockMode.value = mode;
    isPeaceEnabled.value = false;

    final duration = mode.duration;
    if (duration != null) {
      final expiry = (now ?? DateTime.now()).add(duration);
      unlockExpiresAt.value = expiry;
      _revertTimer = Timer(duration, () {
        enablePeaceMode(showToast: true);
      });
    } else {
      unlockExpiresAt.value = null;
    }

    if (_storageEnabled) {
      try {
        GStorage.setting.put(
          _manualUnlockKey,
          mode == PeaceAutoRevertDuration.manual,
        );
      } catch (_) {}
    }

    if (showToast) {
      SmartDialog.showToast(switch (mode) {
        PeaceAutoRevertDuration.min15 => '已临时关闭平和模式，15 分钟后自动恢复',
        PeaceAutoRevertDuration.min30 => '已临时关闭平和模式，30 分钟后自动恢复',
        PeaceAutoRevertDuration.untilRestart => '已临时关闭平和模式，重启应用后自动恢复',
        PeaceAutoRevertDuration.manual => '已关闭平和模式（需手动恢复）',
      });
    }
  }

  /// Checks if a timed temporary unlock has expired (called on resume, guardUi & requests).
  void checkAutoRevert({DateTime? now}) {
    final expiry = unlockExpiresAt.value;
    if (!isPeaceEnabled.value && expiry != null) {
      if (!(now ?? DateTime.now()).isBefore(expiry)) {
        enablePeaceMode();
      }
    }
  }

  /// Remaining time for a timed unlock, or null if not in a timed unlock.
  Duration? remainingUnlockDuration({DateTime? now}) {
    final expiry = unlockExpiresAt.value;
    if (isPeaceEnabled.value || expiry == null) return null;
    final diff = expiry.difference(now ?? DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Evaluates a WebView navigation URL against PiliPeace read-only rules
  /// (blocks Bilibili H5 report / appeal / feedback submission pages when
  /// [PeaceCategory.reportAndConflict] is active).
  PeaceDecision evaluateWebUrl(String rawUrl) {
    if (!isPeaceEnabled.value) {
      return const PeaceDecision.allow();
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return const PeaceDecision.allow();
    final host = uri.host.toLowerCase();
    final isBiliHost =
        host == 'bilibili.com' ||
        host.endsWith('.bilibili.com') ||
        host == 'b23.tv';
    if (!isBiliHost) return const PeaceDecision.allow();
    final path = uri.path.toLowerCase();
    const blockedWebFragments = <String>[
      '/h5/comment/report',
      '/h5/user/report',
      '/blackboard/x/act_report',
      '/blackboard/activity-report',
      '/appeal',
      '/report/add',
    ];
    for (final frag in blockedWebFragments) {
      if (path.contains(frag)) {
        const cat = PeaceCategory.reportAndConflict;
        if (categoryFlag(cat).value) {
          return const PeaceDecision.block(category: cat, reason: '平和模式已拦截：网页举报/申诉入口');
        }
      }
    }
    return const PeaceDecision.allow();
  }

  /// Guards a UI action before opening a composer or invoking a write handler.
  /// Returns `true` if allowed, `false` if blocked.
  bool guardUi(
    PeaceCategory category, {
    String? actionLabel,
    bool showToast = true,
  }) {
    checkAutoRevert();
    if (!isBlocked(category)) return true;
    final reason = actionLabel != null
        ? '平和模式已拦截：$actionLabel'
        : category.blockedToast;
    recordBlock(
      category: category,
      method: 'UI',
      endpoint: actionLabel ?? category.name,
      reason: reason,
    );
    if (showToast) {
      showPeaceToast(reason);
    }
    return false;
  }

  /// Records a blocked request or UI action in memory only.
  void recordBlock({
    required PeaceCategory category,
    required String method,
    required String endpoint,
    required String reason,
  }) {
    blockedLogs.insert(
      0,
      PeaceBlockRecord(
        timestamp: DateTime.now(),
        category: category,
        method: method,
        endpoint: endpoint,
        reason: reason,
      ),
    );
    if (blockedLogs.length > PeaceConfig.maxBlockedLogEntries) {
      blockedLogs.removeRange(
        PeaceConfig.maxBlockedLogEntries,
        blockedLogs.length,
      );
    }
  }

  void clearBlockedLogs() => blockedLogs.clear();

  /// Normalizes a full URL or relative path to a clean leading-slash path.
  static String normalizePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '';
    String path;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      path = Uri.tryParse(trimmed)?.path ?? trimmed;
    } else {
      final qIndex = trimmed.indexOf('?');
      path = qIndex >= 0 ? trimmed.substring(0, qIndex) : trimmed;
    }
    if (!path.startsWith('/')) {
      path = '/$path';
    }
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return path;
  }

  /// Evaluates an outgoing HTTP or gRPC request against active Peace rules.
  PeaceDecision evaluateRequest({
    required String method,
    required String path,
    Map<String, dynamic>? queryParameters,
    Object? data,
  }) {
    if (!_initialized) init();
    checkAutoRevert();
    if (!isPeaceEnabled.value) {
      return const PeaceDecision.allow();
    }

    final upperMethod = method.toUpperCase();
    final normalized = normalizePath(path);
    if (normalized.isEmpty) {
      return const PeaceDecision.allow();
    }

    if (upperMethod == 'GET' ||
        upperMethod == 'HEAD' ||
        upperMethod == 'OPTIONS') {
      return const PeaceDecision.allow();
    }

    // 1. Context-aware `/x/v2/reply/top`: allow unpin (`action == 0`), block pin.
    if (normalized == '/x/v2/reply/top') {
      final action = _extractIntField(queryParameters, data, 'action');
      if (action == 0) {
        return const PeaceDecision.allow();
      }
      if (_categoryFlags[PeaceCategory.comments]!.value) {
        return PeaceDecision.block(
          category: PeaceCategory.comments,
          reason: PeaceCategory.comments.blockedToast,
        );
      }
      return const PeaceDecision.allow();
    }

    // 2. Context-aware IM SendMsg (gRPC & Web HTTP): allow recalling own message
    //    (`msgType == MsgType.EN_MSG_TYPE_DRAW_BACK (5)`), block all other sends.
    if (normalized == '/bilibili.im.interface.v1.ImInterface/SendMsg' ||
        normalized == '/web_im/v1/web_im/send_msg') {
      if (_isImDrawBackRequest(data, queryParameters)) {
        return const PeaceDecision.allow();
      }
      if (_categoryFlags[PeaceCategory.directMessages]!.value) {
        return PeaceDecision.block(
          category: PeaceCategory.directMessages,
          reason: PeaceCategory.directMessages.blockedToast,
        );
      }
      return const PeaceDecision.allow();
    }

    // 2.5. Context-aware dynamic visibility: allow tightening to private
    //      (`action == 'private_pub'`), block re-exposing (`public_pub`).
    if (normalized == '/x/dynamic/feed/dyn/private_pub_setting') {
      final action = _extractStringField(queryParameters, data, 'action');
      if (action == 'private_pub') {
        return const PeaceDecision.allow();
      }
      if (_categoryFlags[PeaceCategory.dynamics]!.value) {
        return PeaceDecision.block(
          category: PeaceCategory.dynamics,
          reason: PeaceCategory.dynamics.blockedToast,
        );
      }
      return const PeaceDecision.allow();
    }

    // 3. Exact path rules (covers both REST HTTP and gRPC write endpoints).
    final matchedCategory = _exactPathRules[normalized];
    if (matchedCategory != null) {
      if (_categoryFlags[matchedCategory]!.value) {
        return PeaceDecision.block(
          category: matchedCategory,
          reason: matchedCategory.blockedToast,
        );
      }
      return const PeaceDecision.allow();
    }

    return const PeaceDecision.allow();
  }

  static int? _extractIntField(
    Map<String, dynamic>? queryParameters,
    Object? data,
    String key,
  ) {
    final fromQuery = _parseInt(queryParameters?[key]);
    if (fromQuery != null) return fromQuery;

    if (data is Map) {
      final fromMap = _parseInt(data[key]);
      if (fromMap != null) return fromMap;
    } else if (data is FormData) {
      for (final field in data.fields) {
        if (field.key == key) {
          final parsed = int.tryParse(field.value);
          if (parsed != null) return parsed;
        }
      }
    } else if (data is String && data.contains('$key=')) {
      final parsed = Uri.splitQueryString(data)[key];
      if (parsed != null) return int.tryParse(parsed);
    }
    return null;
  }

  /// Detects whether an IM SendMsg request is strictly a self-recall (`msgType == 5`).
  /// Supports uncompressed & GZip gRPC frames, Map, FormData, and query parameters.
  /// Defaults to `false` (block) on any parse ambiguity.
  static bool _isImDrawBackRequest(
    Object? data,
    Map<String, dynamic>? queryParameters,
  ) {
    if (data is Uint8List) {
      if (data.length < 5) return false;
      try {
        final compressedFlag = data[0];
        if (compressedFlag != 0 && compressedFlag != 1) return false;
        final length =
            ByteData.sublistView(data, 1, 5).getInt32(0, Endian.big);
        if (length < 0 || 5 + length > data.length) return false;
        final framePayload = Uint8List.sublistView(data, 5, 5 + length);
        final protoBytes = compressedFlag == 1
            ? Uint8List.fromList(const GZipDecoder().decodeBytes(framePayload))
            : framePayload;
        final req = ReqSendMsg.fromBuffer(protoBytes);
        return req.hasMsg() && req.msg.msgType == _imDrawBackMsgType;
      } catch (_) {
        return false;
      }
    }
    if (data is Map) {
      final raw = data['msg[msg_type]'] ?? data['msg_type'] ?? data['msgType'];
      if (_parseInt(raw) == _imDrawBackMsgType) return true;
    } else if (data is FormData) {
      for (final field in data.fields) {
        if (field.key == 'msg[msg_type]' ||
            field.key == 'msg_type' ||
            field.key == 'msgType') {
          if (int.tryParse(field.value) == _imDrawBackMsgType) return true;
        }
      }
    }
    final qRaw =
        queryParameters?['msg[msg_type]'] ??
        queryParameters?['msg_type'] ??
        queryParameters?['msgType'];
    return _parseInt(qRaw) == _imDrawBackMsgType;
  }

  static String? _extractStringField(
    Map<String, dynamic>? queryParameters,
    Object? data,
    String key,
  ) {
    final fromQuery = queryParameters?[key];
    if (fromQuery is String && fromQuery.isNotEmpty) return fromQuery;

    if (data is Map) {
      final fromMap = data[key];
      if (fromMap is String && fromMap.isNotEmpty) return fromMap;
    } else if (data is FormData) {
      for (final field in data.fields) {
        if (field.key == key && field.value.isNotEmpty) {
          return field.value;
        }
      }
    } else if (data is String && data.contains('$key=')) {
      final parsed = Uri.splitQueryString(data)[key];
      if (parsed != null && parsed.isNotEmpty) return parsed;
    }
    return null;
  }

  static int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    return null;
  }
}
