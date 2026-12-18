import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/im/interfaces/v1.pb.dart'
    show ReqSendMsg;
import 'package:PiliPlus/grpc/bilibili/im/type.pb.dart' show Msg, MsgType;
import 'package:PiliPlus/peace/peace_interceptor.dart';
import 'package:PiliPlus/peace/peace_player_recovery.dart';
import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _grpcFrame(List<int> payload) {
  final out = Uint8List(5 + payload.length);
  out[0] = 0; // uncompressed
  ByteData.sublistView(out, 1, 5).setInt32(0, payload.length, Endian.big);
  out.setRange(5, 5 + payload.length, payload);
  return out;
}

void main() {
  late PeacePolicy policy;

  setUp(() {
    policy = PeacePolicy.instance..resetForTest(peaceEnabled: true);
  });

  group('PeacePolicy path normalization', () {
    test('normalizes full URLs, query strings, and trailing slashes', () {
      expect(
        PeacePolicy.normalizePath('https://api.bilibili.com/x/v2/reply/add?a=1'),
        '/x/v2/reply/add',
      );
      expect(
        PeacePolicy.normalizePath('x/v2/dm/post/'),
        '/x/v2/dm/post',
      );
      expect(
        PeacePolicy.normalizePath(
          'https://grpc.biliapi.net/bilibili.im.interface.v1.ImInterface/SendMsg',
        ),
        '/bilibili.im.interface.v1.ImInterface/SendMsg',
      );
    });
  });

  group('PeacePolicy default write & conflict blocking', () {
    test('blocks core HTTP & gRPC write endpoints', () {
      final blockedEndpoints = <String, PeaceCategory>{
        '/x/v2/reply/add': PeaceCategory.comments,
        '/x/v2/reply/hate': PeaceCategory.comments,
        '/x/v2/dm/post': PeaceCategory.danmakuAndLiveChat,
        '/msg/send': PeaceCategory.danmakuAndLiveChat,
        '/x/dynamic/feed/create/dyn': PeaceCategory.dynamics,
        '/x/dynamic/feed/space/set_top': PeaceCategory.dynamics,
        '/x/vote/create': PeaceCategory.dynamics,
        '/pgc/review/short/post': PeaceCategory.pgcReview,
        '/bilibili.im.interface.v1.ImInterface/SendMsg':
            PeaceCategory.directMessages,
        '/web_im/v1/web_im/send_msg': PeaceCategory.directMessages,
        '/bilibili.im.interface.v1.ImInterface/ShareList': PeaceCategory.sharing,
        '/x/v2/reply/report': PeaceCategory.reportAndConflict,
        '/x/dm/report/add': PeaceCategory.reportAndConflict,
        '/ajax/report/add': PeaceCategory.reportAndConflict,
        '/av/v1/SuperChat/report': PeaceCategory.reportAndConflict,
        '/x/v2/view/dislike': PeaceCategory.reportAndConflict,
        '/x/member/web/face/update': PeaceCategory.profileAndPrivacy,
        '/x/member/app/uname/update': PeaceCategory.profileAndPrivacy,
        '/x/member/app/sign/update': PeaceCategory.profileAndPrivacy,
        '/x/member/app/sex/update': PeaceCategory.profileAndPrivacy,
        '/x/member/app/birthday/update': PeaceCategory.profileAndPrivacy,
      };

      for (final entry in blockedEndpoints.entries) {
        final decision = policy.evaluateRequest(
          method: 'POST',
          path: entry.key,
        );
        expect(
          decision.blocked,
          isTrue,
          reason: '${entry.key} should be blocked in Peace Mode',
        );
        expect(decision.category, entry.value);
      }
    });

    test('allows read-only GET requests and positive interaction writes', () {
      expect(
        policy.evaluateRequest(method: 'GET', path: '/x/v2/reply/main').blocked,
        isFalse,
      );
      for (final allowedPost in const [
        '/x/v2/view/like',
        '/x/v2/view/coin/add',
        '/x/web-interface/archive/like/triple',
        '/x/v2/reply/action',
        '/x/vote/do_vote',
        '/x/v3/fav/resource/deal',
        '/x/v2/history/toview/add',
        '/x/v2/feed/dislike',
      ]) {
        expect(
          policy.evaluateRequest(method: 'POST', path: allowedPost).blocked,
          isFalse,
          reason: '$allowedPost should be allowed in Peace Mode',
        );
      }
    });

    test('allows stop-loss self-delete, recall, unpin, and privacy-tightening', () {
      for (final stopLossPost in const [
        '/x/v2/reply/del',
        '/x/dm/recall',
        '/x/dynamic/feed/operate/remove',
        '/x/dynamic/feed/space/rm_top',
        '/x/dynamic/feed/dyn/private_pub_setting',
        '/pgc/review/short/del',
      ]) {
        expect(
          policy.evaluateRequest(method: 'POST', path: stopLossPost).blocked,
          isFalse,
          reason: '$stopLossPost is stop-loss and should be allowed',
        );
      }
    });

    test('context-aware /x/v2/reply/top allows unpin (0) and blocks pin (1)', () {
      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/x/v2/reply/top',
              data: {'action': 0},
            )
            .blocked,
        isFalse,
      );
      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/x/v2/reply/top',
              data: {'action': 1},
            )
            .blocked,
        isTrue,
      );
    });

    test('context-aware IM SendMsg allows gRPC & HTTP drawback (5) and blocks text (1)', () {
      final drawBackReq = ReqSendMsg(
        msg: Msg(msgType: MsgType.EN_MSG_TYPE_DRAW_BACK.value),
      );
      final textReq = ReqSendMsg(
        msg: Msg(msgType: MsgType.EN_MSG_TYPE_TEXT.value),
      );

      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/bilibili.im.interface.v1.ImInterface/SendMsg',
              data: _grpcFrame(drawBackReq.writeToBuffer()),
            )
            .blocked,
        isFalse,
      );
      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/bilibili.im.interface.v1.ImInterface/SendMsg',
              data: _grpcFrame(textReq.writeToBuffer()),
            )
            .blocked,
        isTrue,
      );
      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/web_im/v1/web_im/send_msg',
              data: FormData.fromMap({'msg[msg_type]': '5'}),
            )
            .blocked,
        isFalse,
      );
      expect(
        policy
            .evaluateRequest(
              method: 'POST',
              path: '/web_im/v1/web_im/send_msg',
              data: FormData.fromMap({'msg[msg_type]': '1'}),
            )
            .blocked,
        isTrue,
      );
    });

    test('allows personal-boundary and follow relation/modify acts (1..7)', () {
      for (final act in const [1, 2, 3, 4, 5, 6, 7]) {
        final d = policy.evaluateRequest(
          method: 'POST',
          path: '/x/relation/modify',
          data: {'fid': 12345, 'act': act},
        );
        expect(d.blocked, isFalse, reason: 'act=$act should be allowed');
      }
    });
  });

  group('PeacePolicy toggles, auto-revert & pure isBlocked', () {
    test('category toggle disables blocking for that category only', () {
      policy.setCategoryEnabled(PeaceCategory.comments, false);
      expect(
        policy.evaluateRequest(method: 'POST', path: '/x/v2/reply/add').blocked,
        isFalse,
      );
      expect(
        policy.evaluateRequest(method: 'POST', path: '/x/v2/dm/post').blocked,
        isTrue,
      );
    });

    test('temporary unlock expires via checkAutoRevert without mutating in isBlocked', () {
      final t0 = DateTime.now();
      policy.unlockTemporarily(PeaceAutoRevertDuration.min15, now: t0);
      expect(policy.isPeaceEnabled.value, isFalse);
      // Pure read during build must not mutate state
      expect(policy.isBlocked(PeaceCategory.comments), isFalse);

      // Before expiry -> allowed
      expect(
        policy.remainingUnlockDuration(now: t0.add(const Duration(minutes: 5))),
        const Duration(minutes: 10),
      );
      // After expiry -> checkAutoRevert restores Peace Mode
      policy.checkAutoRevert(now: t0.add(const Duration(minutes: 16)));
      expect(policy.isPeaceEnabled.value, isTrue);
      expect(policy.isBlocked(PeaceCategory.comments), isTrue);
    });
  });

  group('PeaceInterceptor Dio integration', () {
    test('rejects blocked POST with DioExceptionType.cancel and PeaceBlockedException', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com'));
      dio.interceptors.add(const PeaceInterceptor());

      DioException? caught;
      try {
        await dio.post('/x/v2/reply/add', data: {'message': 'hello'});
      } on DioException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.type, DioExceptionType.cancel);
      expect(caught.error, isA<PeaceBlockedException>());
      expect(policy.blockedLogs, hasLength(1));
      expect(policy.blockedLogs.first.endpoint, '/x/v2/reply/add');
    });

    test('matches uri.path fallback when baseUrl carries path prefix', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com/x/v2'));
      dio.interceptors.add(const PeaceInterceptor());

      DioException? caught;
      try {
        await dio.post('/reply/add', data: {'message': 'hello'});
      } on DioException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.type, DioExceptionType.cancel);
      expect(caught.error, isA<PeaceBlockedException>());
    });
  });

  group('WebView report/appeal URL guard', () {
    test('blocks Bilibili H5 report and appeal pages under reportAndConflict', () {
      final d1 = policy.evaluateWebUrl('https://www.bilibili.com/h5/comment/report?oid=123');
      expect(d1.blocked, isTrue);
      expect(d1.category, PeaceCategory.reportAndConflict);

      final d2 = policy.evaluateWebUrl('https://www.bilibili.com/appeal/?avid=123');
      expect(d2.blocked, isTrue);

      final d3 = policy.evaluateWebUrl('https://www.bilibili.com/video/BV1xx411c7mD');
      expect(d3.blocked, isFalse);

      policy.setCategoryEnabled(PeaceCategory.reportAndConflict, false);
      expect(
        policy.evaluateWebUrl('https://www.bilibili.com/h5/comment/report?oid=123').blocked,
        isFalse,
      );
    });
  });

  group('Playback & media pass-through + error mapping', () {
    test('never intercepts playback, heartbeat, danmaku/subtitle, or seek requests', () {
      const allowedPlaybackPaths = <String>[
        '/x/player/wbi/playurl',
        '/pgc/player/web/playurl',
        '/x/click-interface/web/heartbeat',
        '/x/v2/history/report',
        '/bilibili.community.service.dm.v1.DM/DmSegMobile',
        '/bilibili.community.service.dm.v1.DM/DmView',
        '/x/player/videoshot',
      ];
      for (final p in allowedPlaybackPaths) {
        expect(
          policy.evaluateRequest(method: 'POST', path: p).blocked,
          isFalse,
          reason: 'Playback path $p must never be blocked',
        );
        expect(
          policy.evaluateRequest(method: 'GET', path: p).blocked,
          isFalse,
          reason: 'GET playback path $p must never be blocked',
        );
      }
    });

    test('blocks /x/note/add and public_pub while allowing private_pub tightening', () {
      final noteRes = policy.evaluateRequest(method: 'POST', path: '/x/note/add');
      expect(noteRes.blocked, isTrue);
      expect(noteRes.category, PeaceCategory.dynamics);

      final tighten = policy.evaluateRequest(
        method: 'POST',
        path: '/x/dynamic/feed/dyn/private_pub_setting',
        data: {'action': 'private_pub'},
      );
      expect(tighten.blocked, isFalse);

      final expose = policy.evaluateRequest(
        method: 'POST',
        path: '/x/dynamic/feed/dyn/private_pub_setting',
        data: {'action': 'public_pub'},
      );
      expect(expose.blocked, isTrue);
      expect(expose.category, PeaceCategory.dynamics);
    });

    test('maps raw media_kit errors to concise Chinese messages without leaking stack traces', () {
      final dec = PeacePlayerRecovery.mapErrorMessage(
        'Could not open codec h264_mediacodec: -12',
      );
      expect(dec.kind, PeacePlayerErrorKind.decoder);
      expect(dec.message.contains('软解'), isTrue);
      expect(dec.message.contains('mediacodec'), isFalse);

      final seek = PeacePlayerRecovery.mapErrorMessage(
        'mpv error seeking to 123.4s',
        isSeek: true,
      );
      expect(seek.kind, PeacePlayerErrorKind.seek);
      expect(seek.message.contains('进度跳转'), isTrue);

      final net = PeacePlayerRecovery.mapErrorMessage(
        'tcp: ffurl_read returned 0xdfb9b0bb https://upos.example.com/secret',
      );
      expect(net.kind, PeacePlayerErrorKind.network);
      expect(net.message.contains('https://'), isFalse);
    });
  });
}
