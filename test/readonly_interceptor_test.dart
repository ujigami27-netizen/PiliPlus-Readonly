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
}
