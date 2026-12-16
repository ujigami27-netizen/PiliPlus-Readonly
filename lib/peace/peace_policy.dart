import 'dart:async';

import 'package:PiliPlus/peace/peace_config.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';

/// Granular categories controlled by PiliPeace Read-Only (Peace) Mode.
enum PeaceCategory {
  comments(
    key: 'peace_block_comments',
    title: '屏蔽评论发布与互动冲突',
    subtitle: '隐藏发评/回复入口，拦截发评、删评、置顶、点踩（保留看评论与点赞）',
    blockedToast: '平和模式已拦截评论写入操作',
  ),
  danmakuAndLiveChat(
    key: 'peace_block_danmaku_live',
    title: '屏蔽弹幕与直播发言',
    subtitle: '隐藏发弹幕与直播发言栏，拦截发送/撤回（保留看弹幕、屏蔽词与点赞）',
    blockedToast: '平和模式已拦截弹幕或直播发言',
  ),
  dynamics(
    key: 'peace_block_dynamics',
    title: '屏蔽动态发布与转发',
    subtitle: '隐藏发动态/转发/编辑入口，拦截图文上传与发投票（保留浏览、点赞与参与投票）',
    blockedToast: '平和模式已拦截动态写入操作',
  ),
  pgcReview(
    key: 'peace_block_pgc_review',
    title: '屏蔽番剧短评发布',
    subtitle: '隐藏番剧/影视短评撰写入口，拦截发布/修改/删除/点踩（保留阅读与点赞）',
    blockedToast: '平和模式已拦截短评写入操作',
  ),
  directMessages(
    key: 'peace_block_dm_send',
    title: '私信仅限只读',
    subtitle: '隐藏私信输入栏并拦截发送/转发，完整保留聊天记录与系统通知查看',
    blockedToast: '平和模式：私信当前为只读状态',
  ),
  sharing(
    key: 'peace_block_share',
    title: '屏蔽站内与系统分享',
    subtitle: '隐藏分享按钮并拦截系统分享面板（保留本地保存图片与长按复制）',
    blockedToast: '平和模式已屏蔽分享功能',
  ),
  reportAndConflict(
    key: 'peace_block_report_conflict',
    title: '屏蔽举报、拉黑与移除粉丝',
    subtitle: '拦截各类举报、拉黑、移粉与踩视频（保留关注/取关/特别关注/取消拉黑）',
    blockedToast: '平和模式已拦截举报或拉黑操作',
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
/// 1. Default-safe: Peace Mode and all 7 write-blocking categories default to ON.
/// 2. Dual-layer defense: UI entry points check [isBlocked] / [guardUi], while
///    [PeaceInterceptor] enforces [evaluateRequest] on every HTTP & gRPC call.
/// 3. Memory-only temporary unlock (except explicit [PeaceAutoRevertDuration.manual]):
///    temporary unlocks expire automatically on timer or app restart.
/// 4. Zero disk persistence for blocked logs to protect privacy.
class PeacePolicy {
  PeacePolicy._internal();

  static final PeacePolicy instance = PeacePolicy._internal();

  static const String _manualUnlockKey = 'peace_manual_unlocked';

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
  static const Map<String, PeaceCategory> _exactPathRules = {
    // 1. Comments (HTTP)
    '/x/v2/reply/add': PeaceCategory.comments,
    '/x/v2/reply/del': PeaceCategory.comments,
    '/x/v2/reply/top': PeaceCategory.comments,
    '/x/v2/reply/hate': PeaceCategory.comments,
    '/x/v2/reply/subject/modify': PeaceCategory.comments,

    // 2. Video Danmaku & Live Chat (HTTP)
    '/x/v2/dm/post': PeaceCategory.danmakuAndLiveChat,
    '/x/dm/recall': PeaceCategory.danmakuAndLiveChat,
    '/x/v2/dm/edit/state': PeaceCategory.danmakuAndLiveChat,
    '/msg/send': PeaceCategory.danmakuAndLiveChat,
    '/liveact/user_silent': PeaceCategory.danmakuAndLiveChat,

    // 3. Dynamics & Opus publishing / editing / removing / media upload (HTTP)
    '/x/dynamic/feed/create/dyn': PeaceCategory.dynamics,
    '/dynamic_svr/v1/dynamic_svr/create': PeaceCategory.dynamics,
    '/x/dynamic/feed/edit/dyn': PeaceCategory.dynamics,
    '/x/dynamic/feed/operate/remove': PeaceCategory.dynamics,
    '/x/dynamic/feed/space/set_top': PeaceCategory.dynamics,
    '/x/dynamic/feed/space/rm_top': PeaceCategory.dynamics,
    '/x/dynamic/feed/dyn/private_pub_setting': PeaceCategory.dynamics,
    '/x/dynamic/feed/draw/upload_bfs': PeaceCategory.dynamics,
    '/x/upload/web/image': PeaceCategory.dynamics,
    '/x/vote/create': PeaceCategory.dynamics,
    '/x/vote/update': PeaceCategory.dynamics,
    '/x/new-reserve/up/reserve/create': PeaceCategory.dynamics,
    '/x/new-reserve/up/reserve/update': PeaceCategory.dynamics,

    // 4. PGC / Bangumi Short Reviews (HTTP)
    '/pgc/review/short/post': PeaceCategory.pgcReview,
    '/pgc/review/short/modify': PeaceCategory.pgcReview,
    '/pgc/review/short/del': PeaceCategory.pgcReview,
    '/pgc/review/action/dislike': PeaceCategory.pgcReview,

    // 5. Direct Messages Sending & Share-to-DM (gRPC + HTTP)
    '/bilibili.im.interface.v1.ImInterface/SendMsg':
        PeaceCategory.directMessages,
    '/web_im/v1/web_im/send_msg': PeaceCategory.directMessages,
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
  };

  /// Relation modify acts blocked under [PeaceCategory.reportAndConflict]:
  /// 1=follow, 2=unfollow, 3=quiet-follow, 4=un-quiet-follow, 6=unblock -> ALLOWED
  /// 5=block user, 7=remove fan -> BLOCKED
  static const Set<int> _blockedRelationActs = {5, 7};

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

  /// Whether [category] is currently blocked (reactive inside Obx).
  bool isBlocked(PeaceCategory category) {
    if (!_initialized) init();
    checkAutoRevert();
    return isPeaceEnabled.value && _categoryFlags[category]!.value;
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

  /// Checks if a timed temporary unlock has expired (called on resume & requests).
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

  /// Guards a UI action before opening a composer or invoking a write handler.
  /// Returns `true` if allowed, `false` if blocked.
  bool guardUi(
    PeaceCategory category, {
    String? actionLabel,
    bool showToast = true,
  }) {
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
    // Strip trailing slash except root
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

    // Read-only GET/HEAD/OPTIONS requests are always allowed unless explicitly matched
    // (none of the Bilibili write endpoints use GET, except safety check on relation/report).
    if (upperMethod == 'GET' ||
        upperMethod == 'HEAD' ||
        upperMethod == 'OPTIONS') {
      return const PeaceDecision.allow();
    }

    // 1. Exact path rules (covers both REST HTTP and gRPC endpoints).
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

    // 2. Context-aware rule for `/x/relation/modify`:
    //    Allow follow (1), unfollow (2), quiet follow (3), un-quiet follow (4),
    //    unblock (6); block blacklist (5) and remove fan (7).
    if (normalized == '/x/relation/modify') {
      final act = _extractRelationAct(queryParameters, data);
      if (act != null &&
          _blockedRelationActs.contains(act) &&
          _categoryFlags[PeaceCategory.reportAndConflict]!.value) {
        final label = act == 5 ? '拉黑用户' : '移除粉丝';
        return PeaceDecision.block(
          category: PeaceCategory.reportAndConflict,
          reason: '平和模式已拦截：$label',
        );
      }
    }

    return const PeaceDecision.allow();
  }

  static int? _extractRelationAct(
    Map<String, dynamic>? queryParameters,
    Object? data,
  ) {
    final fromQuery = _parseInt(queryParameters?['act']);
    if (fromQuery != null) return fromQuery;

    if (data is Map) {
      final fromMap = _parseInt(data['act']);
      if (fromMap != null) return fromMap;
    } else if (data is FormData) {
      for (final field in data.fields) {
        if (field.key == 'act') {
          final parsed = int.tryParse(field.value);
          if (parsed != null) return parsed;
        }
      }
    } else if (data is String && data.contains('act=')) {
      final parsed = Uri.splitQueryString(data)['act'];
      if (parsed != null) return int.tryParse(parsed);
    }
    return null;
  }

  static int? _parseInt(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    return null;
  }
}
