import 'dart:typed_data';

import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:PiliPlus/http/readonly_interceptor.dart';
import 'package:dio/dio.dart';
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

void main() {
  setUp(ReadOnlyPolicy.resetDefaultsForTest);
  tearDown(ReadOnlyPolicy.resetDefaultsForTest);

  group('PiliPeace 平和模式核心策略', () {
    test('默认开启平和模式，所有核心写接口规则组均被正确拦截并归类', () {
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

    test('关系接口精细区分：默认放行关注/取关/特别关注，始终拦截拉黑与移除粉丝', () {
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 1},
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 2},
        ),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/relation/tag/special/add'),
        isFalse,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 5},
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 123, 'act': 7},
        ),
        isTrue,
      );
    });

    test('细分偏好子开关可动态收紧关注、点赞三连与投票', () {
      ReadOnlyPolicy.setAllowFollow(false);
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 1, 'act': 1},
        ),
        isTrue,
      );
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/relation/tag/special/add'),
        isTrue,
      );

      ReadOnlyPolicy.setAllowLikeAndCoin(false);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/view/like'), isTrue);
      expect(
        ReadOnlyInterceptor.isBlockedPath('/x/web-interface/archive/like/triple'),
        isTrue,
      );

      ReadOnlyPolicy.setAllowVote(false);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/vote/do_vote'), isTrue);
    });

    test('切换为非平和模式后完全放行原版接口，切回平和模式立即恢复拦截', () {
      ReadOnlyPolicy.setPeaceMode(false);
      expect(ReadOnlyPolicy.isPeaceMode, isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isFalse);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/dm/post'), isFalse);
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 1, 'act': 5},
        ),
        isFalse,
      );

      ReadOnlyPolicy.setPeaceMode(true);
      expect(ReadOnlyInterceptor.isBlockedPath('/x/v2/reply/add'), isTrue);
      expect(
        ReadOnlyInterceptor.isBlockedPath(
          '/x/relation/modify',
          data: {'fid': 1, 'act': 5},
        ),
        isTrue,
      );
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
    test('平和模式拦截写请求并记录内存诊断日志，非平和模式透明放行', () async {
      final adapter = _FakeAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(const ReadOnlyInterceptor());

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

      // 关注放行
      final followRes = await dio.post(
        '/x/relation/modify',
        data: {'fid': 1, 'act': 1},
      );
      expect(followRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(1));

      // 切到非平和模式，发评论请求透明放行
      ReadOnlyPolicy.setPeaceMode(false);
      final replyRes = await dio.post(
        '/x/v2/reply/add',
        data: {'message': 'peace off'},
      );
      expect(replyRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(2));
    });
  });
}
