import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:PiliPlus/grpc/bilibili/im/interfaces/v1.pb.dart'
    show ReqSendMsg;
import 'package:PiliPlus/grpc/bilibili/im/type.pb.dart' show Msg, MsgType;
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/http/readonly_interceptor.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdapter implements HttpClientAdapter {
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    return ResponseBody.fromString('{"code":0,"message":"ok"}', 200);
  }

  @override
  void close({bool force = false}) {}
}

Uint8List _buildImSendMsgFrame(
  MsgType msgType, {
  String content = '123456',
  String devId = 'dev',
}) {
  final req = ReqSendMsg(
    msg: Msg(
      senderUid: Int64(1),
      receiverType: 1,
      receiverId: Int64(2),
      msgType: msgType.value,
      content: content,
    ),
    devId: devId,
  );
  return GrpcReq.compressProtobuf(req.writeToBuffer());
}

void main() {
  setUp(ReadOnlyPolicy.resetDefaultsForTest);
  tearDown(ReadOnlyPolicy.resetDefaultsForTest);

  group('PiliPeace 平和模式核心策略', () {
    test('默认开启平和模式，所有核心对外输出写接口规则组均被正确拦截并归类', () {
      expect(ReadOnlyPolicy.isPeaceMode, isTrue);
      expect(ReadOnlyPolicy.ruleGroups, isNotEmpty);

      for (final group in ReadOnlyPolicy.ruleGroups) {
        for (final path in group.paths) {
          final matched = ReadOnlyPolicy.matchBlockedRule(path);
          expect(matched, isNotNull, reason: '平和模式下应拦截: $path');
          expect(matched!.id, equals(group.id));
          expect(ReadOnlyInterceptor.isBlockedPath(path), isTrue);
        }
      }
    });

    test('无害删除、撤回、取消置顶与收紧可见范围等止损操作在平和模式下放行', () {
      // 删除评论、撤回弹幕、删除动态、取消置顶动态、可见范围、互动设置、删除番剧短评
      const allowedPaths = <String>[
        '/x/v2/reply/del',
        '/x/dm/recall',
        '/x/dynamic/feed/operate/remove',
        '/x/dynamic/feed/space/rm_top',
        '/x/dynamic/feed/dyn/private_pub_setting',
        '/x/v2/reply/subject/modify',
        '/pgc/review/short/del',
      ];
      for (final path in allowedPaths) {
        expect(
          ReadOnlyInterceptor.isBlockedPath(path),
          isFalse,
          reason: '无害清理/止损操作应放行: $path',
        );
      }

      // 评论取消置顶（action=0）放行，置顶（action=1）拦截
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/v2/reply/top',
          data: {'oid': 1, 'rpid': 2, 'action': 0},
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/v2/reply/top',
          data: {'oid': 1, 'rpid': 2, 'action': 1},
        ),
        isTrue,
      );

      // 新增/编辑输出与动态置顶仍严格拦截
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/dynamic/feed/space/set_top'),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/dynamic/feed/edit/dyn'),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath('/pgc/review/short/modify'),
        isTrue,
      );
    });

    test('私信接口精细区分：精准放行撤回（gRPC 压缩/未压缩与 Map），严格拦截发消息与异常载荷', () {
      const grpcPath =
          'https://grpc.biliapi.net/bilibili.im.interface.v1.ImInterface/SendMsg';
      // 短帧（未压缩）撤回放行
      final shortDrawBack = _buildImSendMsgFrame(
        MsgType.EN_MSG_TYPE_DRAW_BACK,
        content: '987654321',
      );
      expect(shortDrawBack[0], equals(0));
      expect(
        ReadOnlyInterceptor.isBlockedPath(grpcPath, data: shortDrawBack),
        isFalse,
      );

      // 长帧（触发 GZip 压缩）撤回放行
      final gzipDrawBack = _buildImSendMsgFrame(
        MsgType.EN_MSG_TYPE_DRAW_BACK,
        content: '9876543210' * 10,
        devId: '00000000-0000-4000-8000-000000000000',
      );
      expect(gzipDrawBack[0], equals(1));
      expect(
        ReadOnlyInterceptor.isBlockedPath(grpcPath, data: gzipDrawBack),
        isFalse,
      );

      // 发送文字、图片私信严格拦截
      final textMsg = _buildImSendMsgFrame(
        MsgType.EN_MSG_TYPE_TEXT,
        content: '{"content":"hello"}',
      );
      final picMsg = _buildImSendMsgFrame(
        MsgType.EN_MSG_TYPE_PIC,
        content: '{"url":"https://example.com/a.jpg"}',
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(grpcPath, data: textMsg),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(grpcPath, data: picMsg),
        isTrue,
      );

      // 畸形/空载荷按安全优先默认拦截
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          grpcPath,
          data: Uint8List.fromList([0, 0, 0, 10, 1, 2]),
        ),
        isTrue,
      );

      // Web IM Map 格式同样支持区分
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/web_im/v1/web_im/send_msg',
          data: {'msg[msg_type]': 5},
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/web_im/v1/web_im/send_msg',
          data: {'msg[msg_type]': 1},
        ),
        isTrue,
      );
    });

    test('带域名与 query 参数的写接口正确拦截，query 中出现路径不误拦读接口', () {
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          'https://api.bilibili.com/x/v2/reply/add?csrf=abc123',
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          'https://grpc.biliapi.net/bilibili.im.interface.v1.ImInterface/SendMsg',
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          'https://api.bilibili.com/x/web-interface/view?redirect=/x/v2/reply/add',
        ),
        isFalse,
      );
    });

    test('关系接口默认放行关注/取关/特别关注及拉黑/移除粉丝，关闭关注子开关不误伤拉黑与移粉', () {
      for (final act in [1, 2, 5, 6, 7]) {
        expect(
          ReadOnlyInterceptor.isBlockedPath(
            '/x/relation/modify',
            data: {'fid': 123, 'act': act},
          ),
          isFalse,
          reason: '默认平和模式下 act=$act 应放行',
        );
      }
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/relation/tag/special/add'),
        isFalse,
      );

      // 收紧关注子开关：拦截关注/取关/特别关注，但仍放行拉黑/取消拉黑/移除粉丝
      ReadOnlyPolicy.setAllowFollow(false);
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 1},
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 2},
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/relation/tag/special/add'),
        isTrue,
      );
      for (final act in [5, 6, 7]) {
        expect(
          ReadOnlyInterceptor.isBlockedPath(
            '/x/relation/modify',
            data: {'fid': 123, 'act': act},
          ),
          isFalse,
          reason: '关闭关注开关不应误拦个人边界管理 act=$act',
        );
      }
    });

    test('细分偏好子开关可动态收紧点赞三连（含音频 gRPC）与投票', () {
      ReadOnlyPolicy.setAllowLikeAndCoin(false);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/view/like'), isTrue);
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/web-interface/archive/like/triple'),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/bilibili.app.listener.v1.Listener/ThumbUp',
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/bilibili.app.listener.v1.Listener/TripleLike',
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/bilibili.app.listener.v1.Listener/CoinAdd',
        ),
        isTrue,
      );

      ReadOnlyPolicy.setAllowVote(false);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/vote/do_vote'), isTrue);
    });

    test('FormData 载荷可正确解析关系操作、评论置顶与私信撤回参数', () {
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/v2/reply/top',
          data: FormData.fromMap({'oid': 1, 'rpid': 2, 'action': 0}),
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/v2/reply/top',
          data: FormData.fromMap({'oid': 1, 'rpid': 2, 'action': 1}),
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/web_im/v1/web_im/send_msg',
          data: FormData.fromMap({'msg[msg_type]': 5}),
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/web_im/v1/web_im/send_msg',
          data: FormData.fromMap({'msg[msg_type]': 1}),
        ),
        isTrue,
      );

      ReadOnlyPolicy.setAllowFollow(false);
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: FormData.fromMap({'fid': 1, 'act': 5}),
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: FormData.fromMap({'fid': 1, 'act': 1}),
        ),
        isTrue,
      );
    });

    test('切换为非平和模式后完全放行原版接口，切回平和模式立即恢复拦截', () {
      ReadOnlyPolicy.setPeaceMode(false);
      expect(ReadOnlyPolicy.isPeaceMode, isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/dm/post'), isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/report'), isFalse);

      ReadOnlyPolicy.setPeaceMode(true);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isTrue);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/dm/post'), isTrue);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/report'), isTrue);
    });

    test('支持运行期扩展追加拦截路径与临时放行覆写', () {
      const customPath = '/x/custom/future/write_api';
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isFalse);

      ReadOnlyPolicy.extraBlockedPaths.add(customPath);
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isTrue);

      ReadOnlyPolicy.allowedPaths.add(customPath);
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isFalse);
    });

    test('非平和模式限时到期后自动回弹平和模式，重启恢复策略正确写入标记', () {
      var now = DateTime(2026, 11, 24, 23, 0, 0);
      ReadOnlyPolicy.nowProvider = () => now;

      ReadOnlyPolicy.setNonPeaceMode(duration: const Duration(minutes: 15));
      expect(ReadOnlyPolicy.isPeaceMode, isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isFalse);
      expect(
        ReadOnlyPolicy.remainingNonPeaceDuration?.inMinutes,
        equals(15),
      );

      // 推进 16 分钟后，自动回弹为平和模式并重新拦截
      now = now.add(const Duration(minutes: 16));
      expect(ReadOnlyPolicy.isPeaceMode, isTrue);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isTrue);
      expect(ReadOnlyPolicy.remainingNonPeaceDuration, isNull);

      // 测试「重启自动恢复」哨兵值
      ReadOnlyPolicy.setNonPeaceMode(revertOnRestart: true);
      expect(ReadOnlyPolicy.isPeaceMode, isFalse);
      expect(
        ReadOnlyPolicy.peaceResumeAtMsRx.value,
        equals(ReadOnlyPolicy.resumeOnRestart),
      );
    });
  });

  group('ReadOnlyInterceptor Dio 端到端与诊断日志', () {
    test('平和模式拦截对外输出写请求并放行删除/撤回/拉黑，非平和模式全量透明放行', () async {
      final adapter = _FakeAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(const ReadOnlyInterceptor());

      // 发评论拦截并记录日志
      await expectLater(
        () => dio.post('/x/v2/reply/add', data: {'message': 'test'}),
        throwsA(
          isA<DioException>()
              .having((e) => e.type, 'type', DioExceptionType.badResponse)
              .having((e) => e.response?.statusCode, 'statusCode', 403)
              .having(
                (e) => e.requestOptions.extra[ReadOnlyInterceptor.extraKey],
                'extraKey',
                isTrue,
              ),
        ),
      );
      expect(adapter.requestCount, equals(0));
      expect(ReadOnlyPolicy.blockedLogs.length, equals(1));
      expect(ReadOnlyPolicy.blockedLogs.first.ruleId, equals('comment_write'));

      // 删除自己评论放行
      final delReplyRes = await dio.post('/x/v2/reply/del', data: {'rpid': 1});
      expect(delReplyRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(1));

      // 撤回自己私信放行
      final recallImRes = await dio.post(
        '/bilibili.im.interface.v1.ImInterface/SendMsg',
        data: _buildImSendMsgFrame(MsgType.EN_MSG_TYPE_DRAW_BACK),
      );
      expect(recallImRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(2));

      // 关注与拉黑放行
      final followRes = await dio.post(
        '/x/relation/modify',
        data: {'fid': 1, 'act': 1},
      );
      final blockRes = await dio.post(
        '/x/relation/modify',
        data: {'fid': 2, 'act': 5},
      );
      expect(followRes.statusCode, equals(200));
      expect(blockRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(4));

      // 切到非平和模式，发评论请求透明放行
      ReadOnlyPolicy.setPeaceMode(false);
      final replyRes = await dio.post(
        '/x/v2/reply/add',
        data: {'message': 'peace off'},
      );
      expect(replyRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(5));
    });
  });

  group('源码级防回归静态守护审计', () {
    test('核心统一入口均保留 ReadOnlyPolicy 防线，防止合并上游后漏掉门控', () {
      const guardedFiles = <String>[
        'lib/http/init.dart',
        'lib/main.dart',
        'lib/utils/share_utils.dart',
        'lib/utils/image_utils.dart',
        'lib/utils/page_utils.dart',
        'lib/utils/request_utils.dart',
        'lib/utils/update.dart',
        'lib/common/widgets/dialog/report.dart',
        'lib/common/widgets/dialog/report_member.dart',
        'lib/pages/dynamics_create/view.dart',
        'lib/pages/common/reply/reply_controller.dart',
        'lib/pages/video/reply_reply/controller.dart',
        'lib/pages/video/controller.dart',
        'lib/pages/live_room/controller.dart',
        'lib/pages/whisper_detail/controller.dart',
        'lib/pages/video/introduction/ugc/widgets/triple_mixin.dart',
        'lib/pages/member_profile/view.dart',
        'lib/pages/space_setting/view.dart',
        'lib/pages/video/widgets/player_focus.dart',
      ];
      for (final relPath in guardedFiles) {
        final file = File(relPath);
        expect(file.existsSync(), isTrue, reason: '缺失关键文件: $relPath');
        final content = file.readAsStringSync();
        expect(
          content.contains('ReadOnlyPolicy') ||
              content.contains('ReadOnlyInterceptor'),
          isTrue,
          reason: '关键统一入口缺少平和模式防线: $relPath',
        );
      }

      // 确保 ReadOnlyInterceptor 在 lib/http/init.dart 中早于 RetryInterceptor 注册
      final initContent = File('lib/http/init.dart').readAsStringSync();
      final roIdx = initContent.indexOf('ReadOnlyInterceptor()');
      final retryIdx = initContent.indexOf('RetryInterceptor(');
      expect(roIdx, greaterThan(-1));
      expect(retryIdx, greaterThan(roIdx));
    });

    test('独立 Fork 更新通道配置一致性与链接隔离审计', () {
      final cfg = jsonDecode(
        File('readonly.config.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final forkCfg = cfg['fork'] as Map<String, dynamic>;
      final upstreamCfg = cfg['upstream'] as Map<String, dynamic>;
      final repoPattern = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');

      // 校验独立 Fork 与上游配置格式合法且彻底隔离（避免未来仓库改名只改配置时误伤 CI）
      expect(repoPattern.hasMatch(ReadOnlyPolicy.forkRepo), isTrue);
      expect(repoPattern.hasMatch(forkCfg['repo'] as String), isTrue);
      expect(ReadOnlyPolicy.forkBranch, isNotEmpty);
      expect(forkCfg['branch'], isA<String>());
      expect(ReadOnlyPolicy.upstreamRepo, upstreamCfg['repo']);
      expect(ReadOnlyPolicy.forkRepo, isNot(ReadOnlyPolicy.upstreamRepo));
      expect(forkCfg['repo'], isNot(upstreamCfg['repo']));
      expect(
        ReadOnlyPolicy.forkReleasesApiUrl,
        'https://api.github.com/repos/${ReadOnlyPolicy.forkRepo}/releases/latest',
      );
      expect(ReadOnlyPolicy.upstreamBaseRelease, isNotEmpty);
      expect(upstreamCfg['baseRelease'], isA<String>());
      expect(ReadOnlyPolicy.allowForkUpdateCheck, isTrue);
      expect(ReadOnlyPolicy.allowUpstreamUpdateCheck, isFalse);
      expect(
        ReadOnlyPolicy.forkReleasesApiUrl.contains(ReadOnlyPolicy.upstreamRepo),
        isFalse,
      );

      final updateSrc = File('lib/utils/update.dart').readAsStringSync();
      expect(updateSrc.contains('ReadOnlyPolicy.forkReleasesApiUrl'), isTrue);
      expect(updateSrc.contains('Api.latestApp'), isFalse);

      final aboutSrc = File('lib/pages/about/view.dart').readAsStringSync();
      expect(aboutSrc.contains('ReadOnlyPolicy.forkRepoUrl'), isTrue);
      expect(aboutSrc.contains('ReadOnlyPolicy.forkReleasesUrl'), isTrue);
      expect(aboutSrc.contains('ReadOnlyPolicy.forkIssuesUrl'), isTrue);
      expect(aboutSrc.contains('Constants.sourceCodeUrl'), isFalse);

      final logsSrc =
          File('lib/pages/setting/pages/logs.dart').readAsStringSync();
      expect(logsSrc.contains('ReadOnlyPolicy.forkIssuesUrl'), isTrue);
      expect(logsSrc.contains('Constants.sourceCodeUrl'), isFalse);

      // Android 预测性返回手势防回归守护（Manifest + Theme + 独立补丁脚本）
      final manifestSrc =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        manifestSrc.contains('android:enableOnBackInvokedCallback="true"'),
        isTrue,
      );
      final themeSrc = File('lib/utils/theme_utils.dart').readAsStringSync();
      expect(
        themeSrc.contains('PredictiveBackPageTransitionsBuilder()'),
        isTrue,
      );
      expect(File('scripts/patch_pilipeace.ps1').existsSync(), isTrue);
    });

    test('独立 Fork 更新版本比对与 APK 资产匹配逻辑', () {
      const sameCommitRelease = <String, dynamic>{
        'tag_name': 'pilipeace-v2.2.1-dfec171',
        'published_at': '2026-12-11T12:10:00Z',
        'assets': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'PiliPeace-arm64-dfec171.apk',
            'browser_download_url':
                'https://example.com/PiliPeace-arm64-dfec171.apk',
          },
        ],
      };
      final buildBeforePublish =
          DateTime.parse('2026-12-11T12:05:00Z').millisecondsSinceEpoch ~/ 1000;

      // 同提交前 7 位即便发布时间略晚于构建时间，也不应误报新版本
      expect(
        ReadOnlyPolicy.isNewerForkRelease(
          release: sameCommitRelease,
          currentBuildTime: buildBeforePublish,
          currentCommitHash: 'dfec171d40000000000000000000000000000000',
        ),
        isFalse,
      );

      // 新提交且发布时间晚于当前构建时判定有新版本
      expect(
        ReadOnlyPolicy.isNewerForkRelease(
          release: sameCommitRelease,
          currentBuildTime: buildBeforePublish,
          currentCommitHash: 'e7e85b0ca0000000000000000000000000000000',
        ),
        isTrue,
      );

      // 发布时间早于当前构建时判定无需更新
      final buildAfterPublish =
          DateTime.parse('2026-12-11T12:20:00Z').millisecondsSinceEpoch ~/ 1000;
      expect(
        ReadOnlyPolicy.isNewerForkRelease(
          release: sameCommitRelease,
          currentBuildTime: buildAfterPublish,
          currentCommitHash: 'e7e85b0ca0000000000000000000000000000000',
        ),
        isFalse,
      );

      // draft 与 prerelease 版本不向普通用户推送更新提醒
      expect(
        ReadOnlyPolicy.isNewerForkRelease(
          release: <String, dynamic>{
            ...sameCommitRelease,
            'prerelease': true,
          },
          currentBuildTime: buildBeforePublish,
          currentCommitHash: 'e7e85b0ca0000000000000000000000000000000',
        ),
        isFalse,
      );
      expect(
        ReadOnlyPolicy.isNewerForkRelease(
          release: <String, dynamic>{
            ...sameCommitRelease,
            'draft': true,
          },
          currentBuildTime: buildBeforePublish,
          currentCommitHash: 'e7e85b0ca0000000000000000000000000000000',
        ),
        isFalse,
      );

      // Android arm64-v8a 设备精准匹配 PiliPeace-arm64-*.apk
      expect(
        ReadOnlyPolicy.pickForkReleaseAssetUrl(
          sameCommitRelease,
          platform: 'android',
          supportedAbis: const <String>['arm64-v8a', 'armeabi-v7a'],
        ),
        'https://example.com/PiliPeace-arm64-dfec171.apk',
      );

      // 缺少匹配资产时返回 null 以回退 Releases 页面
      expect(
        ReadOnlyPolicy.pickForkReleaseAssetUrl(
          const <String, dynamic>{'tag_name': 'v2.2.2', 'assets': <dynamic>[]},
          platform: 'android',
          supportedAbis: const <String>['arm64-v8a'],
        ),
        isNull,
      );

      // 仅支持 32 位的设备绝不能被回退到 arm64 安装包（否则会下载到无法安装的包）
      expect(
        ReadOnlyPolicy.pickForkReleaseAssetUrl(
          sameCommitRelease,
          platform: 'android',
          supportedAbis: const <String>['armeabi-v7a', 'armeabi'],
        ),
        isNull,
      );

      // 未标注 ABI 的单一通用安装包允许作为回退
      expect(
        ReadOnlyPolicy.pickForkReleaseAssetUrl(
          const <String, dynamic>{
            'tag_name': 'v2.2.2',
            'assets': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'PiliPeace.apk',
                'browser_download_url': 'https://example.com/PiliPeace.apk',
              },
            ],
          },
          platform: 'android',
          supportedAbis: const <String>['armeabi-v7a'],
        ),
        'https://example.com/PiliPeace.apk',
      );
    });

    test('全库 SharePlus.instance.share 调用点均受平和模式保护', () {
      final shareCallers = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();
        if (content.contains('SharePlus.instance.share')) {
          final normPath = entity.path.replaceAll('\\', '/');
          shareCallers.add(normPath);
          expect(
            content.contains('ReadOnlyPolicy'),
            isTrue,
            reason: '检测到未接入平和模式门控的分享调用点: $normPath',
          );
        }
      }
      expect(shareCallers, isNotEmpty);
    });

    test('全库 HTTP 写接口 (post/put/delete) 100% 穷举防回归审计', () {
      // 关闭全部细分偏好开关，检验所有受管写接口是否均可被 ReadOnlyPolicy 拦截
      ReadOnlyPolicy.setAllowFollow(false);
      ReadOnlyPolicy.setAllowLikeAndCoin(false);
      ReadOnlyPolicy.setAllowVote(false);

      final apiSrc = File('lib/http/api.dart').readAsStringSync();
      final apiPaths = <String, String>{};
      final constReg = RegExp(
        r'''static\s+const\s+(?:String\s+)?(\w+)\s*=\s*['"]([^'"]+)['"]''',
      );
      for (final m in constReg.allMatches(apiSrc)) {
        apiPaths[m.group(1)!] = m.group(2)!;
      }

      // 经人工逐条审查确认的无害/本地/登录/收藏/止损写接口白名单；
      // 上游同步若新增任何未登记写接口，此测试会立刻红灯拦截。
      const reviewedSafeHttpWriteApis = <String>{
        // 登录、鉴权、风控与设备初始化
        'activateBuvidApi',
        'appSmsCode',
        'gaiaVgateRegister',
        'gaiaVgateValidate',
        'getTVCode',
        'logInByAppSms',
        'loginByPwdApi',
        'logout',
        'oauth2AccessToken',
        'preCapture',
        'qrcodePoll',
        'safeCenterSmsCode',
        'safeCenterSmsVerify',
        // 观看心跳、历史、稍后再看、只读商城分页与日常经验
        'clearHistory',
        'copyToview',
        'delHistory',
        'heartBeat',
        'historyReport',
        'liveTraceE',
        'liveTraceX',
        'mediaListHistory',
        'moveToview',
        'pauseHistory',
        'roomEntryAction',
        'spaceShop',
        'toViewClear',
        'toViewDel',
        'toViewLater',
        'vipExpAdd',
        // 收藏夹、笔记删除、追番与预约
        'addFavArticle',
        'addFavPugv',
        'addFavTopic',
        'addFolder',
        'cleanFav',
        'communityAction',
        'copyFav',
        'delFavArticle',
        'delFavPugv',
        'delFavTopic',
        'delNote',
        'delPublishNote',
        'deleteFolder',
        'dynReserve',
        'editFolder',
        'favFavFolder',
        'favSeason',
        'favVideo',
        'moveFav',
        'pgcAdd',
        'pgcDel',
        'pgcUpdate',
        'sortFav',
        'sortFavFolder',
        'spaceReserve',
        'spaceReserveCancel',
        'unfavAll',
        'unfavFavFolder',
        'unfavFolder',
        'unfavSeason',
        'uploadImage',
        // 关注分组、屏蔽词、免打扰、会话/系统消息清理、空间隐私与粉丝牌个人管理
        'addShieldKeyword',
        'addUsers',
        'createFollowTag',
        'danmakuFilterAdd',
        'danmakuFilterDel',
        'delFansMedal',
        'delFollowTag',
        'delMsgfeed',
        'delShieldKeyword',
        'delSysMsg',
        'liveEditPlugs',
        'liveSetSilent',
        'liveShieldUser',
        'msgSetNotice',
        'removeMsg',
        'setLiveFavTag',
        'setMsgDnd',
        'setPushSs',
        'setTop',
        'sortFollowTag',
        'spaceSettingMod',
        'takeOffFansMedal',
        'updateFollowTag',
        'wearFansMedal',
        // 无害止损与降曝光操作（删除自己评论/动态/短评、撤回弹幕、取消置顶、可见范围/评论设置）
        'danmakuRecall',
        'dynPrivatePubSetting',
        'pgcReviewDel',
        'removeDynamic',
        'replyDel',
        'replySubjectModify',
        'rmTopDyn',
      };

      final blockCommentReg = RegExp(r'/\*[\s\S]*?\*/');
      final lineCommentReg = RegExp(r'^\s*//.*$', multiLine: true);
      final reqWriteReg = RegExp(
        r'Request\(\)\s*\.(?:post|put|delete|patch)\s*(?:<[^>]*>)?\s*\(([^,]+)',
      );
      final apiRefReg = RegExp(r'\bApi\.(\w+)\b');

      // 非 Api.* 形式的直接字面量写路径，验证其已被 ReadOnlyPolicy 拦截
      const directProfilePaths = <String>[
        '/x/member/web/face/update',
        '/x/member/app/uname/update',
        '/x/member/app/sign/update',
        '/x/member/app/sex/update',
        '/x/member/app/birthday/update',
      ];
      for (final p in directProfilePaths) {
        expect(
          ReadOnlyPolicy.matchBlockedRule(p)?.id,
          'profile_write',
          reason: '公开资料修改接口必须受 profile_write 规则拦截: $p',
        );
      }

      final uncovered = <String>[];
      final unexpectedNonApi = <String>[];

      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normPath = entity.path.replaceAll('\\', '/');
        if (normPath == 'lib/grpc/grpc_req.dart') continue;

        final cleaned = entity
            .readAsStringSync()
            .replaceAll(blockCommentReg, '')
            .replaceAll(lineCommentReg, '');

        for (final m in reqWriteReg.allMatches(cleaned)) {
          final firstArg = m.group(1)!.trim();
          final apiMatches = apiRefReg.allMatches(firstArg).toList();
          if (apiMatches.isEmpty) {
            final isKnownDirectProfile =
                firstArg == "'/x/member/web/face/update'" ||
                firstArg == r"'/x/member/app/${type.name}/update'";
            if (!firstArg.contains('SponsorBlockApi.') &&
                !isKnownDirectProfile) {
              unexpectedNonApi.add('$normPath: $firstArg');
            }
            continue;
          }
          for (final am in apiMatches) {
            final apiName = am.group(1)!;
            final rawPath = apiPaths[apiName];
            if (rawPath == null) {
              uncovered.add('$apiName (未在 lib/http/api.dart 解析到路径)');
              continue;
            }
            // 将 dart 字符串插值前缀替换为占位主机，便于走统一路径匹配逻辑
            final testPath = rawPath.replaceAll(RegExp(r'\$\{[^}]+\}'), '');
            final isBlocked =
                ReadOnlyPolicy.matchBlockedRule(testPath) != null;
            if (!isBlocked && !reviewedSafeHttpWriteApis.contains(apiName)) {
              uncovered.add('$apiName => $rawPath');
            }
          }
        }
      }

      expect(
        unexpectedNonApi,
        isEmpty,
        reason: '发现未知非 Api.* 写请求调用，请审查: $unexpectedNonApi',
      );

      // 绕过 Request() 封装、直接用 dio 发写请求的调用不在上方穷举范围内，必须人工审查
      final directDioWriteReg = RegExp(
        r'\bdio\s*\.\s*(?:post|put|delete|patch)\s*(?:<[^>]*>)?\s*\(',
      );
      final directDioCallers = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normPath = entity.path.replaceAll('\\', '/');
        if (normPath == 'lib/http/init.dart') continue;
        final cleaned = entity
            .readAsStringSync()
            .replaceAll(blockCommentReg, '')
            .replaceAll(lineCommentReg, '');
        if (directDioWriteReg.hasMatch(cleaned)) {
          directDioCallers.add(normPath);
        }
      }
      expect(
        directDioCallers,
        isEmpty,
        reason: '发现绕过 Request() 直接使用 dio 的写请求，请审查: $directDioCallers',
      );
      expect(
        uncovered,
        isEmpty,
        reason: '发现上游新增或未登记的 HTTP 写接口，请审查并纳入拦截规则或白名单: $uncovered',
      );
    });

    test('全库 gRPC 端点 (lib/grpc/url.dart) 100% 穷举防回归审计', () {
      ReadOnlyPolicy.setAllowFollow(false);
      ReadOnlyPolicy.setAllowLikeAndCoin(false);
      ReadOnlyPolicy.setAllowVote(false);

      final grpcSrc = File('lib/grpc/url.dart').readAsStringSync();
      final constReg = RegExp(
        r'''static\s+const\s+(?:String\s+)?(\w+)\s*=\s*['"]([^'"]+)['"]''',
      );
      final rawMap = <String, String>{};
      for (final m in constReg.allMatches(grpcSrc)) {
        rawMap[m.group(1)!] = m.group(2)!;
      }

      const servicePrefixes = <String>{
        'dynV1',
        'dynV2',
        'opusV2',
        'reply',
        'im',
        'im2',
        'viewunite',
        'audio',
        'space',
      };

      const reviewedSafeGrpcEndpoints = <String>{
        'popular',
        'dynRed',
        'opusSpaceFlow',
        'opusDetail',
        'dynSpace',
        'likeList',
        'repostList',
        'dmSegMobile',
        'dmView',
        'mainList',
        'detailList',
        'foldList',
        'dialogList',
        'replyInfo',
        'searchItem',
        'translateReply',
        'shareList',
        'sessionMain',
        'sessionSecondary',
        'clearUnread',
        'sessionUpdate',
        'pinSession',
        'unpinSession',
        'deleteSessionList',
        'getImSettings',
        'setImSettings',
        'keywordBlockingList',
        'keywordBlockingAdd',
        'keywordBlockingDelete',
        'syncFetchSessionMsgs',
        'getTotalUnread',
        'sessionDetail',
        'view',
        'audioPlayUrl',
        'audioPlayList',
        'searchArchive',
      };

      final uncovered = <String>[];
      for (final entry in rawMap.entries) {
        if (servicePrefixes.contains(entry.key)) continue;
        var resolved = entry.value;
        resolved = resolved.replaceAllMapped(
          RegExp(r'\$(\w+)'),
          (m) => rawMap[m.group(1)!] ?? m.group(0)!,
        );
        final isBlocked = ReadOnlyPolicy.matchBlockedRule(resolved) != null;
        if (!isBlocked && !reviewedSafeGrpcEndpoints.contains(entry.key)) {
          uncovered.add('${entry.key} => $resolved');
        }
      }

      expect(
        uncovered,
        isEmpty,
        reason: '发现上游新增或未登记的 gRPC 端点，请审查并纳入拦截规则或白名单: $uncovered',
      );

      // 所有 gRPC 调用必须经由 GrpcUrl 常量，否则上方穷举会被绕过
      final grpcCallReg = RegExp(
        r'GrpcReq\.request\s*(?:<[^>]*>)?\s*\(\s*([^,]+)',
      );
      final inlineGrpcCalls = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final normPath = entity.path.replaceAll('\\', '/');
        for (final m in grpcCallReg.allMatches(entity.readAsStringSync())) {
          final arg = m.group(1)!.trim();
          if (!RegExp(r'^GrpcUrl\.\w+$').hasMatch(arg)) {
            inlineGrpcCalls.add('$normPath: $arg');
          }
        }
      }
      expect(
        inlineGrpcCalls,
        isEmpty,
        reason: '发现未使用 GrpcUrl 常量的 gRPC 调用，请审查: $inlineGrpcCalls',
      );
    });

    test('全局定时自动回弹实时驱动 Rx 切换', () async {
      // 全局一次性定时器到期后应自动切回平和模式并清空 resumeAt，驱动全 App Obx 实时收敛
      ReadOnlyPolicy.setNonPeaceMode(
        duration: const Duration(milliseconds: 40),
      );
      expect(ReadOnlyPolicy.peaceModeRx.value, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(ReadOnlyPolicy.peaceModeRx.value, isTrue);
      expect(
        ReadOnlyPolicy.peaceResumeAtMsRx.value,
        ReadOnlyPolicy.resumeManual,
      );
    });

    test('重设非平和会话时旧定时器会被取消，不误打断新会话', () async {
      ReadOnlyPolicy.setNonPeaceMode(
        duration: const Duration(milliseconds: 40),
      );
      ReadOnlyPolicy.setPeaceMode(true);
      ReadOnlyPolicy.setNonPeaceMode(
        duration: const Duration(milliseconds: 300),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(ReadOnlyPolicy.peaceModeRx.value, isFalse);
      ReadOnlyPolicy.setPeaceMode(true);
    });

    test('全库 Request().get 只读接口零误伤碰撞审计', () {
      ReadOnlyPolicy.setAllowFollow(false);
      ReadOnlyPolicy.setAllowLikeAndCoin(false);
      ReadOnlyPolicy.setAllowVote(false);

      final apiSrc = File('lib/http/api.dart').readAsStringSync();
      final apiPaths = <String, String>{};
      final constReg = RegExp(
        r'''static\s+const\s+(?:String\s+)?(\w+)\s*=\s*['"]([^'"]+)['"]''',
      );
      for (final m in constReg.allMatches(apiSrc)) {
        apiPaths[m.group(1)!] = m.group(2)!;
      }

      final blockCommentReg = RegExp(r'/\*[\s\S]*?\*/');
      final lineCommentReg = RegExp(r'^\s*//.*$', multiLine: true);
      final reqGetReg = RegExp(
        r'Request\(\)\s*\.get\s*(?:<[^>]*>)?\s*\(([^,\)]+)',
      );
      final apiRefReg = RegExp(r'\bApi\.(\w+)\b');

      final falsePositives = <String>[];
      for (final entity in Directory('lib/http').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final cleaned = entity
            .readAsStringSync()
            .replaceAll(blockCommentReg, '')
            .replaceAll(lineCommentReg, '');
        for (final m in reqGetReg.allMatches(cleaned)) {
          for (final am in apiRefReg.allMatches(m.group(1)!)) {
            final name = am.group(1)!;
            final raw = apiPaths[name];
            if (raw == null) continue;
            final testPath = raw.replaceAll(RegExp(r'\$\{[^}]+\}'), '');
            final hit = ReadOnlyPolicy.matchBlockedRule(testPath);
            if (hit != null) {
              falsePositives.add('$name ($raw) -> ${hit.id}');
            }
          }
        }
      }
      expect(
        falsePositives,
        isEmpty,
        reason: '检测到只读 GET 接口被拦截规则子串误伤: $falsePositives',
      );
    });

    test('全部高危读接口不被误拦，全部关键 gRPC 写接口均被正确覆盖', () {
      const safeReadPaths = <String>[
        '/bilibili.main.community.reply.v1.Reply/MainList',
        '/bilibili.main.community.reply.v1.Reply/DetailList',
        '/bilibili.app.viewunite.v1.View/View',
        '/bilibili.community.service.dm.v1.DM/DmSegMobile',
        '/bilibili.app.listener.v1.Listener/PlayURL',
        '/bilibili.im.interface.v1.ImInterface/SyncFetchSessionMsgs',
        '/pgc/season/episode/community',
      ];
      for (final p in safeReadPaths) {
        expect(
          ReadOnlyInterceptor.isBlockedPath(p),
          isFalse,
          reason: '读接口绝不能被误拦: $p',
        );
      }
    });
  });
}
