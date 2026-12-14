import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/im/interfaces/v1.pb.dart'
    show ReqSendMsg;
import 'package:PiliPlus/grpc/bilibili/im/type.pb.dart' show MsgType;
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:archive/archive.dart' show GZipDecoder;
import 'package:dio/dio.dart' show FormData;
import 'package:get/get.dart';

/// 单条拦截规则组定义
class ReadOnlyRuleGroup {
  const ReadOnlyRuleGroup({
    required this.id,
    required this.label,
    required this.paths,
    this.enabled = true,
  });

  final String id;
  final String label;
  final List<String> paths;
  final bool enabled;
}

/// 运行期拦截诊断记录（仅存于内存，不落盘、不上传）
class ReadOnlyBlockedLog {
  const ReadOnlyBlockedLog({
    required this.time,
    required this.method,
    required this.path,
    required this.ruleId,
    required this.ruleLabel,
  });

  final DateTime time;
  final String method;
  final String path;
  final String ruleId;
  final String ruleLabel;
}

/// PiliPeace 集中式和平模式（防误触只读保护）策略与能力注册表。
///
/// 设计原则：
/// 1. 默认开启和平模式（[isPeaceMode] == true），仅拦截会产生对外新信息输出、
///    公开社交痕迹或隐私泄露风险的操作（发评论/弹幕/私信/动态/短评、分享、举报等）；
/// 2. 避免误伤无害操作与止损能力：允许删除自己的评论/动态/短评、撤回自己的私信与弹幕、
///    调整动态可见范围/互动设置/取消置顶，以及拉黑/移除粉丝等个人边界管理；
/// 3. 支持在设置深处经警告与冷静期倒计时后完整切换回原版模式（所有上游代码无损保留）；
/// 4. 不写死规则：支持运行期子开关、自定义追加拦截与临时放行覆写；
/// 5. 单一事实来源：界面门控、网络拦截器、关于页说明与诊断日志全部由此驱动。
abstract final class ReadOnlyPolicy {
  /// 品牌名称
  static const String appName = 'PiliPeace';

  /// 当前策略版本
  static const String policyVersion = 'v5.0 (PiliPeace)';

  /// 统一的只读拦截提示文案
  static const String blockedMessage = '平和模式已拦截该操作';

  /// 独立 Fork 仓库与分支（支持构建期 --dart-define 动态注入，仓库改名无需改源码）
  static const String forkRepo = String.fromEnvironment(
    'PILIPEACE_REPO',
    defaultValue: 'ujigami27-netizen/PiliPlus-Readonly',
  );
  static const String forkBranch = String.fromEnvironment(
    'PILIPEACE_BRANCH',
    defaultValue: 'readonly',
  );
  static const String upstreamRepo = String.fromEnvironment(
    'PILIPEACE_UPSTREAM_REPO',
    defaultValue: 'bggRGjQaUbCoE/PiliPlus',
  );
  static const String upstreamBaseRelease = String.fromEnvironment(
    'PILIPEACE_UPSTREAM_BASE',
    defaultValue: '2.2.1',
  );

  static const String forkRepoUrl = 'https://github.com/$forkRepo';
  static const String forkReleasesUrl = '$forkRepoUrl/releases';
  static const String forkLatestReleaseUrl = '$forkRepoUrl/releases/latest';
  static const String forkReleasesApiUrl =
      'https://api.github.com/repos/$forkRepo/releases/latest';
  static const String forkCommitsUrl = '$forkRepoUrl/commits/$forkBranch';
  static const String forkIssuesUrl = '$forkRepoUrl/issues';
  static const String upstreamRepoUrl = 'https://github.com/$upstreamRepo';

  static String forkCommitUrl(String commitHash) =>
      '$forkRepoUrl/commit/$commitHash';

  /// 解除和平模式前的冷静期时长（秒）
  static const int unlockCooldownSeconds = 10;

  /// 是否允许检查 PiliPeace 独立 Fork 更新（默认开启，指向本仓库 Releases）
  static const bool allowForkUpdateCheck = bool.fromEnvironment(
    'RO_ALLOW_FORK_UPDATE',
    defaultValue: true,
  );

  /// 始终禁止连向上游原版 Release 通道，防止误装回非平和版本
  static const bool allowUpstreamUpdateCheck = false;

  /// 手动点击检查更新且更新检查关闭或受限时的提示文案
  static const String updateMessage =
      '请前往 PiliPeace 仓库 Releases 页面获取新版';

  // ---- 运行期可切换的响应式状态（默认安全只读） ----

  /// 可注入时钟，便于单元测试确定性验证限时自动回弹
  static DateTime Function() nowProvider = DateTime.now;

  /// 非平和模式自动恢复平和的策略：0=手动恢复，-1=下次启动自动恢复，>0=到期时间戳(ms)
  static const int resumeManual = 0;
  static const int resumeOnRestart = -1;

  static final RxBool peaceModeRx = true.obs;
  static final RxInt peaceResumeAtMsRx = resumeManual.obs;
  static final RxBool allowFollowRx = true.obs;
  static final RxBool allowLikeAndCoinRx = true.obs;
  static final RxBool allowVoteRx = true.obs;
  static final RxBool allowReadOnlyWhisperRx = true.obs;

  static bool _storageBound = false;
  static Timer? _autoRevertTimer;

  static void _cancelAutoRevertTimer() {
    _autoRevertTimer?.cancel();
    _autoRevertTimer = null;
  }

  static void _scheduleAutoRevert() {
    _cancelAutoRevertTimer();
    if (peaceModeRx.value) return;
    final resumeAt = peaceResumeAtMsRx.value;
    if (resumeAt <= 0) return;
    final diffMs = resumeAt - nowProvider().millisecondsSinceEpoch;
    if (diffMs <= 0) {
      setPeaceMode(true);
      return;
    }
    _autoRevertTimer = Timer(Duration(milliseconds: diffMs), () {
      _autoRevertTimer = null;
      checkAutoRevert();
      if (!peaceModeRx.value && peaceResumeAtMsRx.value > 0) {
        _scheduleAutoRevert();
      }
    });
  }

  /// 仅存于内存的最近拦截记录（最多保留 50 条）
  static const int maxBlockedLogs = 50;
  static final RxList<ReadOnlyBlockedLog> blockedLogs =
      <ReadOnlyBlockedLog>[].obs;

  /// 启动时在 GStorage.init() 之后调用，加载持久化偏好
  static void initFromStorage() {
    _storageBound = true;
    final box = GStorage.setting;
    final savedPeace =
        box.get(SettingBoxKey.peaceModeEnabled, defaultValue: true) as bool;
    final savedResumeAt =
        box.get(SettingBoxKey.peaceModeResumeAt, defaultValue: resumeManual)
            as int;
    peaceModeRx.value = savedPeace;
    peaceResumeAtMsRx.value = savedResumeAt;

    // 若设为「重启自动恢复」或定时已到期，启动时自动回到平和模式；未到期则挂载定时回弹器
    if (!savedPeace &&
        (savedResumeAt == resumeOnRestart ||
            (savedResumeAt > 0 &&
                nowProvider().millisecondsSinceEpoch >= savedResumeAt))) {
      setPeaceMode(true);
    } else if (!savedPeace && savedResumeAt > 0) {
      _scheduleAutoRevert();
    }

    allowFollowRx.value =
        box.get(SettingBoxKey.peaceAllowFollow, defaultValue: true) as bool;
    allowLikeAndCoinRx.value =
        box.get(SettingBoxKey.peaceAllowLikeAndCoin, defaultValue: true)
            as bool;
    allowVoteRx.value =
        box.get(SettingBoxKey.peaceAllowVote, defaultValue: true) as bool;
    allowReadOnlyWhisperRx.value =
        box.get(SettingBoxKey.peaceAllowReadOnlyWhisper, defaultValue: true)
            as bool;
  }

  /// O(1) 检查非平和模式是否已到期，若到期立即自动回弹平和模式
  static bool checkAutoRevert() {
    if (peaceModeRx.value) return false;
    final resumeAt = peaceResumeAtMsRx.value;
    if (resumeAt > 0 && nowProvider().millisecondsSinceEpoch >= resumeAt) {
      setPeaceMode(true);
      return true;
    }
    return false;
  }

  /// 主开关：当前是否处于平和（只读）模式（自动校验限时到期回弹）
  static bool get isPeaceMode {
    checkAutoRevert();
    return peaceModeRx.value;
  }

  /// 非平和模式下距离自动恢复平和的剩余时间（未设定时返回 null）
  static Duration? get remainingNonPeaceDuration {
    if (isPeaceMode) return null;
    final resumeAt = peaceResumeAtMsRx.value;
    if (resumeAt <= 0) return null;
    final diff = resumeAt - nowProvider().millisecondsSinceEpoch;
    return diff > 0 ? Duration(milliseconds: diff) : Duration.zero;
  }

  /// 子能力：当前是否允许关注/取关/特别关注（非和平模式恒为 true）
  static bool get canFollow => !isPeaceMode || allowFollowRx.value;

  /// 子能力：当前是否允许点赞/点踩/三连/投币（非和平模式恒为 true）
  static bool get canLikeAndCoin => !isPeaceMode || allowLikeAndCoinRx.value;

  /// 子能力：当前是否允许参与投票（非和平模式恒为 true）
  static bool get canVote => !isPeaceMode || allowVoteRx.value;

  /// 子能力：当前是否显示只读消息/私信入口（非和平模式恒为 true）
  static bool get canReadWhisper => !isPeaceMode || allowReadOnlyWhisperRx.value;

  static void setPeaceMode(bool value) {
    if (value) {
      _cancelAutoRevertTimer();
    }
    peaceModeRx.value = value;
    if (value) {
      peaceResumeAtMsRx.value = resumeManual;
    }
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceModeEnabled, value);
      if (value) {
        GStorage.setting.put(SettingBoxKey.peaceModeResumeAt, resumeManual);
      }
    }
  }

  /// 切换为非平和模式，并配置自动回弹策略（限时 / 重启自动恢复 / 手动）
  static void setNonPeaceMode({
    Duration? duration,
    bool revertOnRestart = false,
  }) {
    final int resumeAt;
    if (duration != null && duration > Duration.zero) {
      resumeAt = nowProvider().add(duration).millisecondsSinceEpoch;
    } else if (revertOnRestart) {
      resumeAt = resumeOnRestart;
    } else {
      resumeAt = resumeManual;
    }
    peaceResumeAtMsRx.value = resumeAt;
    peaceModeRx.value = false;
    if (resumeAt > 0) {
      _scheduleAutoRevert();
    } else {
      _cancelAutoRevertTimer();
    }
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceModeResumeAt, resumeAt);
      GStorage.setting.put(SettingBoxKey.peaceModeEnabled, false);
    }
  }

  static void setAllowFollow(bool value) {
    allowFollowRx.value = value;
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceAllowFollow, value);
    }
  }

  static void setAllowLikeAndCoin(bool value) {
    allowLikeAndCoinRx.value = value;
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceAllowLikeAndCoin, value);
    }
  }

  static void setAllowVote(bool value) {
    allowVoteRx.value = value;
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceAllowVote, value);
    }
  }

  static void setAllowReadOnlyWhisper(bool value) {
    allowReadOnlyWhisperRx.value = value;
    if (_storageBound) {
      GStorage.setting.put(SettingBoxKey.peaceAllowReadOnlyWhisper, value);
    }
  }

  static void resetDefaultsForTest() {
    _cancelAutoRevertTimer();
    nowProvider = DateTime.now;
    peaceModeRx.value = true;
    peaceResumeAtMsRx.value = resumeManual;
    allowFollowRx.value = true;
    allowLikeAndCoinRx.value = true;
    allowVoteRx.value = true;
    allowReadOnlyWhisperRx.value = true;
    extraBlockedPaths.clear();
    allowedPaths.clear();
    blockedLogs.clear();
  }

  static void recordBlocked({
    required String method,
    required String path,
    required ReadOnlyRuleGroup rule,
  }) {
    blockedLogs.insert(
      0,
      ReadOnlyBlockedLog(
        time: nowProvider(),
        method: method,
        path: path,
        ruleId: rule.id,
        ruleLabel: rule.label,
      ),
    );
    if (blockedLogs.length > maxBlockedLogs) {
      blockedLogs.removeRange(maxBlockedLogs, blockedLogs.length);
    }
  }

  static void clearBlockedLogs() => blockedLogs.clear();

  /// `/x/relation/modify` 中属于个人边界管理（拉黑/取消拉黑/移除粉丝）的 act 值，
  /// 不产生公开对外信息输出，平和模式下始终放行（5=拉黑, 6=取消拉黑, 7=移除粉丝）
  static const Set<int> personalBoundaryRelationActs = <int>{5, 6, 7};

  /// 私信撤回对应的 MsgType（MsgType.EN_MSG_TYPE_DRAW_BACK = 5），属于止损操作，精准放行
  static final int imDrawBackMsgType = MsgType.EN_MSG_TYPE_DRAW_BACK.value;

  static const ReadOnlyRuleGroup followWriteRule = ReadOnlyRuleGroup(
    id: 'follow_write',
    label: '关注 / 取关 / 特别关注',
    paths: <String>[
      '/x/relation/modify',
      '/x/relation/tag/special/add',
      '/x/relation/tag/special/del',
    ],
  );

  static const ReadOnlyRuleGroup commentTopRule = ReadOnlyRuleGroup(
    id: 'comment_top',
    label: '置顶评论（允许取消置顶）',
    paths: <String>['/x/v2/reply/top'],
  );

  static const ReadOnlyRuleGroup likeAndCoinRule = ReadOnlyRuleGroup(
    id: 'like_and_coin',
    label: '点赞 / 点踩 / 三连 / 投币',
    paths: <String>[
      '/x/v2/view/like',
      '/x/v2/view/dislike',
      '/x/web-interface/archive/like/triple',
      '/pgc/season/episode/like/triple',
      '/x/v2/view/coin/add',
      '/x/v2/reply/action',
      '/x/v2/reply/hate',
      '/x/v2/dm/thumbup/add',
      '/like/likeReportV3',
      '/x/dynamic/feed/dyn/thumb',
      '/pgc/review/action/like',
      '/pgc/review/action/dislike',
      '/x/topic/like',
      '/x/copyright-music-publicity/bgm/wish/update',
      '/bilibili.app.listener.v1.Listener/ThumbUp',
      '/bilibili.app.listener.v1.Listener/TripleLike',
      '/bilibili.app.listener.v1.Listener/CoinAdd',
    ],
  );

  static const ReadOnlyRuleGroup voteDoRule = ReadOnlyRuleGroup(
    id: 'vote_do',
    label: '参与投票',
    paths: <String>['/x/vote/do_vote'],
  );

  /// 和平模式下始终拦截的核心对外输出规则组（不拦删除、撤回、取消置顶等降曝光止损操作）
  static const List<ReadOnlyRuleGroup> ruleGroups = <ReadOnlyRuleGroup>[
    ReadOnlyRuleGroup(
      id: 'comment_write',
      label: '发表评论 / 回复 / 举报评论（允许删除自己的评论）',
      paths: <String>[
        '/x/v2/reply/add',
        '/x/v2/reply/report',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'danmaku_write',
      label: '发送弹幕 / 举报弹幕（允许撤回自己的弹幕）',
      paths: <String>[
        '/x/v2/dm/post',
        '/x/dm/report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'whisper_write',
      label: '发送私信 / 举报私信（允许撤回自己的私信）',
      paths: <String>[
        '/web_im/v1/web_im/send_msg',
        'ImInterface/SendMsg',
        '/x/bplus/im/report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'live_write',
      label: '直播间发言 / 弹幕与醒目留言举报',
      paths: <String>[
        '/msg/send',
        '/dMReport/Report',
        '/av/v1/SuperChat/report',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'member_report',
      label: '举报用户',
      paths: <String>[
        '/ajax/report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'dynamic_write',
      label: '动态发布 / 转发 / 编辑 / 置顶 / 传图 / 举报（允许删动态/改可见范围/取消置顶）',
      paths: <String>[
        '/x/dynamic/feed/create',
        '/x/dynamic/feed/edit/dyn',
        '/x/dynamic/feed/space/set_top',
        '/dynamic_svr/create',
        '/dynamic_svr/v1/dynamic_svr/create',
        '/x/dynamic/feed/draw/upload_bfs',
        '/x/dynamic/feed/dynamic_report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'pgc_review_write',
      label: '番剧短评发表 / 编辑（允许删除自己的短评）',
      paths: <String>[
        '/pgc/review/short/post',
        '/pgc/review/short/modify',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'creator_tools_write',
      label: '发起与修改投票 / 主播侧创建与修改预约',
      paths: <String>[
        '/x/vote/create',
        '/x/vote/update',
        '/x/new-reserve/up/reserve/create',
        '/x/new-reserve/up/reserve/update',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'profile_write',
      label: '修改公开个人资料（头像 / 昵称 / 签名 / 性别 / 生日）',
      paths: <String>[
        '/x/member/web/face/update',
        '/x/member/app/uname/update',
        '/x/member/app/sign/update',
        '/x/member/app/sex/update',
        '/x/member/app/birthday/update',
      ],
    ),
  ];

  /// 预留运行期扩展点：可按需追加自定义拦截路径（不写死）
  static final Set<String> extraBlockedPaths = <String>{};

  /// 预留运行期扩展点：可按需临时放行指定路径（优先级高于规则组）
  static final Set<String> allowedPaths = <String>{};

  /// 展开后的全部生效无条件拦截路径（兼容只读视图）
  static List<String> get effectiveBlockedPaths =>
      List<String>.unmodifiable(<String>[
        for (final group in ruleGroups)
          if (group.enabled) ...group.paths,
        ...extraBlockedPaths,
      ]);

  /// 标准化路径：对普通相对路径零对象分配快速返回，对完整 URL/带参路径剥离 query 与 fragment
  static String normalizePath(String rawPath) {
    if (!rawPath.contains('://') &&
        !rawPath.contains('?') &&
        !rawPath.contains('#')) {
      return rawPath;
    }
    final parsed = Uri.tryParse(rawPath);
    if (parsed != null && parsed.path.isNotEmpty) {
      return parsed.path;
    }
    return rawPath.split('?').first.split('#').first;
  }

  /// 按路径 + 请求体/查询参数综合判断是否应拦截
  static ReadOnlyRuleGroup? matchBlockedRule(
    String rawPath, {
    Object? data,
    Map<String, dynamic>? queryParameters,
  }) {
    // 关闭和平模式时完全放行，恢复 100% 原版行为
    if (!isPeaceMode) return null;

    final normalized = normalizePath(rawPath);

    for (final allowed in allowedPaths) {
      if (normalized.contains(allowed)) {
        return null;
      }
    }

    // 精细区分 /x/relation/modify：始终放行拉黑/取消拉黑/移除粉丝，按开关控制关注/取关
    if (normalized.contains('/x/relation/modify')) {
      final act = _extractIntField(data, queryParameters, 'act');
      if (act != null && personalBoundaryRelationActs.contains(act)) {
        return null;
      }
      if (!allowFollowRx.value) {
        return followWriteRule;
      }
      return null;
    }

    // 精细区分 /x/v2/reply/top：放行取消置顶（action == 0），拦截置顶操作
    if (normalized.contains('/x/v2/reply/top')) {
      final action = _extractIntField(data, queryParameters, 'action');
      if (action == 0) {
        return null;
      }
      return commentTopRule;
    }

    // 精细区分私信发送接口：仅精准放行「撤回自己的私信」（msgType == 5），拦截其余发送
    if (normalized.contains('ImInterface/SendMsg') ||
        normalized.contains('/web_im/v1/web_im/send_msg')) {
      if (_isImDrawBackRequest(data, queryParameters)) {
        return null;
      }
    }

    // 可选子开关：关注（特别关注）
    if (!allowFollowRx.value) {
      for (final p in followWriteRule.paths) {
        if (p != '/x/relation/modify' && normalized.contains(p)) {
          return followWriteRule;
        }
      }
    }

    // 可选子开关：点赞/点踩/三连/投币
    if (!allowLikeAndCoinRx.value) {
      for (final p in likeAndCoinRule.paths) {
        if (normalized.contains(p)) {
          return likeAndCoinRule;
        }
      }
    }

    // 可选子开关：参与投票
    if (!allowVoteRx.value) {
      for (final p in voteDoRule.paths) {
        if (normalized.contains(p)) {
          return voteDoRule;
        }
      }
    }

    // 核心对外输出规则组
    for (final group in ruleGroups) {
      if (!group.enabled) continue;
      for (final p in group.paths) {
        if (normalized.contains(p)) {
          return group;
        }
      }
    }

    for (final extra in extraBlockedPaths) {
      if (normalized.contains(extra)) {
        return ReadOnlyRuleGroup(
          id: 'custom_extra',
          label: '自定义扩展拦截',
          paths: <String>[extra],
        );
      }
    }
    return null;
  }

  static int? _extractIntField(
    Object? data,
    Map<String, dynamic>? queryParameters,
    String key,
  ) {
    dynamic raw;
    if (data is Map) {
      raw = data[key];
    } else if (data is FormData) {
      for (final entry in data.fields) {
        if (entry.key == key) {
          raw = entry.value;
          break;
        }
      }
    }
    raw ??= queryParameters?[key];
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw);
    return null;
  }

  /// 识别是否为「撤回自己私信」请求（MsgType.EN_MSG_TYPE_DRAW_BACK = 5）。
  ///
  /// 支持解析 gRPC 二进制帧（未压缩 / GZip 压缩）、FormData 与普通表单/Map 参数；
  /// 任何无法确认或解析异常的情况默认返回 false（安全优先，照常拦截）。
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
        return req.hasMsg() && req.msg.msgType == imDrawBackMsgType;
      } catch (_) {
        return false;
      }
    }
    if (data is Map) {
      final raw =
          data['msg[msg_type]'] ?? data['msg_type'] ?? data['msgType'];
      final parsed =
          raw is int ? raw : (raw is String ? int.tryParse(raw) : null);
      if (parsed == imDrawBackMsgType) return true;
    } else if (data is FormData) {
      for (final entry in data.fields) {
        if (entry.key == 'msg[msg_type]' ||
            entry.key == 'msg_type' ||
            entry.key == 'msgType') {
          if (int.tryParse(entry.value) == imDrawBackMsgType) return true;
        }
      }
    }
    final qRaw = queryParameters?['msg[msg_type]'] ??
        queryParameters?['msg_type'] ??
        queryParameters?['msgType'];
    final qParsed =
        qRaw is int ? qRaw : (qRaw is String ? int.tryParse(qRaw) : null);
    return qParsed == imDrawBackMsgType;
  }

  static bool isBlockedPath(
    String rawPath, {
    Object? data,
    Map<String, dynamic>? queryParameters,
  }) =>
      matchBlockedRule(
        rawPath,
        data: data,
        queryParameters: queryParameters,
      ) !=
      null;

  /// 判断独立 Fork 的 GitHub Release 是否比当前构建更新。
  ///
  /// 优先比对 `tag_name` 是否已包含当前 `commitHash` 前 7 位，避免 CI 构建时间戳
  /// 略早于 Release 发布时间几分钟而造成“刚装最新包仍反复弹窗更新”的误报。
  static bool isNewerForkRelease({
    required Map<String, dynamic> release,
    required int currentBuildTime,
    required String currentCommitHash,
  }) {
    if (release['draft'] == true || release['prerelease'] == true) {
      return false;
    }
    final tagName = (release['tag_name'] ?? '').toString().trim();
    if (tagName.isEmpty) return false;

    final normalizedCommit = currentCommitHash.trim().toLowerCase();
    if (normalizedCommit.length >= 7) {
      final shortHash = normalizedCommit.substring(0, 7);
      if (tagName.toLowerCase().contains(shortHash)) {
        return false;
      }
    }

    final rawTime = (release['published_at'] ?? release['created_at'] ?? '')
        .toString()
        .trim();
    if (rawTime.isEmpty) return false;
    final parsed = DateTime.tryParse(rawTime);
    if (parsed == null) return false;

    if (currentBuildTime <= 0) return true;
    final latestSec = parsed.millisecondsSinceEpoch ~/ 1000;
    return latestSec > currentBuildTime;
  }

  /// 从独立 Fork Release 资产列表中挑选最适配当前设备的安装包下载地址。
  ///
  /// 兼容 `PiliPeace-arm64-<sha>.apk` 等简称命名与上游完整 ABI 命名（如 `arm64-v8a`）；
  /// 找不到匹配资产时返回 null，由调用方优雅回退至 Releases 网页。
  static String? pickForkReleaseAssetUrl(
    Map<String, dynamic> release, {
    required String platform,
    List<String> supportedAbis = const <String>[],
    String? ext,
  }) {
    final rawAssets = release['assets'];
    if (rawAssets is! List || rawAssets.isEmpty) return null;

    final assets = <Map<String, dynamic>>[];
    for (final item in rawAssets) {
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final name = map['name']?.toString() ?? '';
        final url = map['browser_download_url']?.toString() ?? '';
        if (name.isNotEmpty && url.isNotEmpty) {
          assets.add(map);
        }
      }
    }
    if (assets.isEmpty) return null;

    final lowerPlatform = platform.toLowerCase();
    final lowerExt = (ext ?? '').trim().toLowerCase();

    if (lowerPlatform == 'android') {
      final apkAssets = assets
          .where((a) => (a['name'] as String).toLowerCase().endsWith('.apk'))
          .toList();
      if (apkAssets.isEmpty) return null;

      final abiKeywords = <String>[];
      for (final abi in supportedAbis) {
        final lowerAbi = abi.toLowerCase();
        if (lowerAbi.isNotEmpty) abiKeywords.add(lowerAbi);
        if (lowerAbi.contains('arm64')) {
          abiKeywords.add('arm64');
        } else if (lowerAbi.contains('armeabi-v7a') || lowerAbi.contains('armv7')) {
          abiKeywords.addAll(const <String>['armv7', 'arm32']);
        } else if (lowerAbi.contains('x86_64')) {
          abiKeywords.add('x64');
        }
      }

      for (final keyword in abiKeywords) {
        for (final asset in apkAssets) {
          if ((asset['name'] as String).toLowerCase().contains(keyword)) {
            return asset['browser_download_url'] as String;
          }
        }
      }
      // 仅当唯一安装包未标注任何 ABI（通用包）时才回退，避免 32 位设备被引导下载 arm64 包
      if (apkAssets.length == 1) {
        final soleName = (apkAssets.first['name'] as String).toLowerCase();
        const abiTokens = <String>['arm64', 'armv7', 'arm32', 'armeabi', 'x86'];
        if (!abiTokens.any(soleName.contains)) {
          return apkAssets.first['browser_download_url'] as String;
        }
      }
      return null;
    }

    for (final asset in assets) {
      final lowerName = (asset['name'] as String).toLowerCase();
      if (lowerName.contains(lowerPlatform) &&
          (lowerExt.isEmpty || lowerName.endsWith(lowerExt))) {
        return asset['browser_download_url'] as String;
      }
    }
    return null;
  }

  /// 生成供「关于」页与和平模式页展示的保护说明文案
  static String buildProtectionSummary() {
    if (!isPeaceMode) {
      return '当前状态：非平和模式（原版完整功能已恢复）。\n\n'
          '你可以随时在「设置 → 隐私设置 → PiliPeace 平和模式」一键重新开启保护。';
    }
    final retained = <String>[
      '观看视频/直播/番剧',
      '搜索与历史',
      '稍后再看与收藏',
      if (allowFollowRx.value) '关注/取关/特别关注与分组',
      '拉黑/移除粉丝与本地屏蔽',
      if (allowLikeAndCoinRx.value) '点赞/点踩/三连/投币',
      if (allowVoteRx.value) '参与投票',
      if (allowReadOnlyWhisperRx.value) '只读查看私信与动态',
      '删除自己的评论/动态/短评与撤回自己的私信/弹幕',
    ];
    final blockedLabels = <String>[
      ...ruleGroups.where((g) => g.enabled).map((g) => '• ${g.label}'),
      '• ${commentTopRule.label}',
      if (!allowFollowRx.value) '• ${followWriteRule.label}',
      if (!allowLikeAndCoinRx.value) '• ${likeAndCoinRule.label}',
      if (!allowVoteRx.value) '• ${voteDoRule.label}',
      '• 上游官方更新通道（已重定向至 PiliPeace 独立 Fork 更新源）',
    ].join('\n');
    return '策略版本：$policyVersion\n'
        '当前状态：平和模式已开启\n\n'
        '已保留：${retained.join('、')}。\n\n'
        '已隐藏并拦截：\n$blockedLabels';
  }
}
