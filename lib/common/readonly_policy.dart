/// 只读版集中式策略与能力注册表。
///
/// 设计原则：
/// 1. 不可变底线：[isReadOnlyBuild] 恒为 true，对外社交输出默认全部拦截；
/// 2. 不写死规则：所有拦截路径按功能分组管理，支持通过 [extraBlockedPaths] 与
///    [allowedPaths] 扩展或覆写，并支持编译期 `--dart-define` 调整能力开关；
/// 3. 单一事实来源：拦截器、关于页说明与更新提示统一从此文件读取，避免多处漂移。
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

abstract final class ReadOnlyPolicy {
  /// 本分支恒为只读构建
  static const bool isReadOnlyBuild = true;

  /// 当前只读策略版本
  static const String policyVersion = 'v4.3';

  /// 统一的只读拦截提示文案
  static const String blockedMessage = '只读版已移除该功能';

  /// 手动点击检查更新时的提示文案
  static const String updateMessage =
      '当前为 PiliPlus 只读版，请通过私有仓库 Releases 或 Actions 获取更新';

  // ---- 可通过 --dart-define 调整的能力开关（留出后续扩展空间） ----

  /// 是否保留关注 / 取关 / 特别关注与分组管理（默认保留）
  static const bool allowFollow = bool.fromEnvironment(
    'RO_ALLOW_FOLLOW',
    defaultValue: true,
  );

  /// 是否保留点赞 / 点踩 / 三连 / 投币（默认保留）
  static const bool allowLikeAndCoin = bool.fromEnvironment(
    'RO_ALLOW_LIKE_COIN',
    defaultValue: true,
  );

  /// 是否保留参与投票（默认保留，仅拦发起/修改投票）
  static const bool allowVote = bool.fromEnvironment(
    'RO_ALLOW_VOTE',
    defaultValue: true,
  );

  /// 是否保留只读查看私信（默认保留，能看不能发）
  static const bool allowReadOnlyWhisper = bool.fromEnvironment(
    'RO_ALLOW_WHISPER_READ',
    defaultValue: true,
  );

  /// 是否允许检查上游官方 Release（默认关闭，防止误装非只读版）
  static const bool allowUpstreamUpdateCheck = bool.fromEnvironment(
    'RO_ALLOW_UPSTREAM_UPDATE',
    defaultValue: false,
  );

  /// `/x/relation/modify` 中属于拉黑/移除粉丝的 act 值（5=拉黑, 6=取消拉黑, 7=移除粉丝）
  static const Set<int> blockedRelationActs = <int>{5, 6, 7};

  static const ReadOnlyRuleGroup relationBlockRule = ReadOnlyRuleGroup(
    id: 'relation_block',
    label: '拉黑 / 取消拉黑 / 移除粉丝',
    paths: <String>['/x/relation/modify'],
  );

  /// 分类管理的写接口拦截规则组
  static const List<ReadOnlyRuleGroup> ruleGroups = <ReadOnlyRuleGroup>[
    ReadOnlyRuleGroup(
      id: 'comment_write',
      label: '评论发表 / 删除 / 举报 / 置顶 / 互动设置',
      paths: <String>[
        '/x/v2/reply/add',
        '/x/v2/reply/del',
        '/x/v2/reply/report',
        '/x/v2/reply/top',
        '/x/v2/reply/subject/modify',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'danmaku_write',
      label: '弹幕发送 / 撤回 / 举报',
      paths: <String>[
        '/x/v2/dm/post',
        '/x/dm/recall',
        '/x/dm/report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'whisper_write',
      label: '私信发送 / 撤回 / 举报',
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
      label: '动态发布 / 转发 / 编辑 / 删除 / 置顶 / 可见范围 / 传图 / 举报',
      paths: <String>[
        '/x/dynamic/feed/create',
        '/x/dynamic/feed/edit/dyn',
        '/x/dynamic/feed/operate/remove',
        '/x/dynamic/feed/space/set_top',
        '/x/dynamic/feed/space/rm_top',
        '/x/dynamic/feed/dyn/private_pub_setting',
        '/dynamic_svr/create',
        '/dynamic_svr/v1/dynamic_svr/create',
        '/x/dynamic/feed/draw/upload_bfs',
        '/x/dynamic/feed/dynamic_report/add',
      ],
    ),
    ReadOnlyRuleGroup(
      id: 'pgc_review_write',
      label: '番剧短评发表 / 编辑 / 删除',
      paths: <String>[
        '/pgc/review/short/post',
        '/pgc/review/short/modify',
        '/pgc/review/short/del',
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
  ];

  /// 预留运行期扩展点：可按需追加自定义拦截路径（不写死）
  static final Set<String> extraBlockedPaths = <String>{};

  /// 预留运行期扩展点：可按需临时放行指定路径（优先级高于规则组）
  static final Set<String> allowedPaths = <String>{};

  /// 展开后的全部生效无条件拦截路径（兼容只读视图）
  static List<String> get effectiveBlockedPaths => List<String>.unmodifiable(<String>[
    for (final group in ruleGroups)
      if (group.enabled) ...group.paths,
    ...extraBlockedPaths,
  ]);

  /// 标准化路径：剥离 query 与 fragment，防止查询参数误命中
  static String normalizePath(String rawPath) {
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
    if (!isReadOnlyBuild) return null;
    final normalized = normalizePath(rawPath);

    for (final allowed in allowedPaths) {
      if (normalized.contains(allowed)) {
        return null;
      }
    }

    // 精细区分 /x/relation/modify：保留关注/取关（act=1..4），仅拦拉黑/移除粉丝（act=5/6/7）
    if (normalized.contains('/x/relation/modify')) {
      if (!allowFollow) return relationBlockRule;
      final act = _extractAct(data, queryParameters);
      if (act != null && blockedRelationActs.contains(act)) {
        return relationBlockRule;
      }
      return null;
    }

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

  static int? _extractAct(
    Object? data,
    Map<String, dynamic>? queryParameters,
  ) {
    dynamic raw;
    if (data is Map) {
      raw = data['act'];
    }
    raw ??= queryParameters?['act'];
    if (raw is int) return raw;
    if (raw is String) return int.tryParse(raw);
    return null;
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

  /// 生成供「关于」页展示的只读保护说明文案（与生效规则保持同步）
  static String buildProtectionSummary() {
    final retained = <String>[
      '观看视频/直播/番剧',
      '搜索与历史',
      '稍后再看与收藏',
      if (allowFollow) '关注/取关/特别关注与分组',
      '本地屏蔽',
      if (allowLikeAndCoin) '点赞/点踩/三连/投币',
      if (allowVote) '参与投票',
      if (allowReadOnlyWhisper) '只读查看私信与动态',
    ];
    final blockedLabels = <String>[
      ...ruleGroups.where((g) => g.enabled).map((g) => '• ${g.label}'),
      '• ${relationBlockRule.label}',
      if (!allowUpstreamUpdateCheck) '• 上游官方自动更新提示',
    ].join('\n');
    return '策略版本：$policyVersion\n\n'
        '已保留：${retained.join('、')}。\n\n'
        '已移除并拦截：\n$blockedLabels';
  }
}
