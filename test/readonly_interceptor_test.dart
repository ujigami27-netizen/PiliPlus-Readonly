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
  tearDown(() {
    ReadOnlyPolicy.extraBlockedPaths.clear();
    ReadOnlyPolicy.allowedPaths.clear();
  });

  group('ReadOnlyPolicy 拦截规则覆盖', () {
    test('所有内置规则组路径均被正确拦截并归类', () {
      expect(ReadOnlyPolicy.isReadOnlyBuild, isTrue);
      expect(ReadOnlyPolicy.ruleGroups, isNotEmpty);

      for (final group in ReadOnlyPolicy.ruleGroups) {
        for (final path in group.paths) {
          final matched = ReadOnlyPolicy.matchBlockedRule(path);
          expect(matched, isNotNull, reason: '路径应被拦截: $path');
          expect(matched!.id, equals(group.id));
          expect(ReadOnlyInterceptor.isBlockedPath(path), isTrue);
        }
      }
    });

    test('带完整域名与 query 参数的写接口也能拦截，且 query 中含关键词不误拦读接口', () {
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

    test('关系接口精细区分：放行关注/取关/特别关注，拦截拉黑与移除粉丝', () {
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

    test('保留的浏览、关注、点赞、三连、投币、收藏、投票与只读私信接口全部放行', () {
      const allowedEndpoints = <String>[
        '/x/web-interface/view',
        '/x/v2/view/like',
        '/x/v2/view/dislike',
        '/x/web-interface/archive/like/triple',
        '/x/v2/view/coin/add',
        '/x/v3/fav/resource/batch-deal',
        '/x/vote/do_vote',
        '/x/v2/dm/thumbup/add',
        '/xlive/app-ucenter/v1/like_info_v3/like/likeReportV3',
        '/pgc/review/action/like',
        '/pgc/review/action/dislike',
        '/pgc/season/episode/community',
        '/x/v2/reply/action',
        '/x/v2/reply/hate',
        '/x/v2/history/report',
        '/x/v2/history/toview/add',
        '/x/relation/tag/special/add',
        '/x/relation/tag/special/del',
        'ImInterface/SyncFetchSessionMsgs',
      ];

      for (final endpoint in allowedEndpoints) {
        expect(
          ReadOnlyInterceptor.isBlockedPath(endpoint),
          isFalse,
          reason: '保留接口不应被误拦: $endpoint',
        );
      }
    });

    test('支持运行期扩展追加拦截路径与临时放行覆写（非硬编码）', () {
      const customPath = '/x/custom/future/write_api';
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isFalse);

      ReadOnlyPolicy.extraBlockedPaths.add(customPath);
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isTrue);
      expect(ReadOnlyPolicy.matchBlockedRule(customPath)?.id, 'custom_extra');

      ReadOnlyPolicy.allowedPaths.add(customPath);
      expect(ReadOnlyInterceptor.isBlockedPath(customPath), isFalse);
    });
  });

  group('ReadOnlyInterceptor Dio 端到端行为', () {
    test('拦截发评论与拉黑请求，放行关注/取关请求', () async {
      final adapter = _FakeAdapter();
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com'))
        ..httpClientAdapter = adapter
        ..interceptors.add(const ReadOnlyInterceptor());

      // 发评论被拦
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

      // 拉黑（act=5）被拦
      await expectLater(
        () => dio.post('/x/relation/modify', data: {'fid': 1, 'act': 5}),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            403,
          ),
        ),
      );
      expect(adapter.requestCount, equals(0));

      // 关注（act=1）与取关（act=2）正常放行
      final followRes = await dio.post(
        '/x/relation/modify',
        data: {'fid': 1, 'act': 1},
      );
      final unfollowRes = await dio.post(
        '/x/relation/modify',
        data: {'fid': 1, 'act': 2},
      );
      expect(followRes.statusCode, equals(200));
      expect(unfollowRes.statusCode, equals(200));
      expect(adapter.requestCount, equals(2));
    });
  });
}
