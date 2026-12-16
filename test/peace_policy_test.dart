import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/peace/peace_interceptor.dart';
import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late PeacePolicy policy;

  setUp(() {
    policy = PeacePolicy.instance..resetForTest(peaceEnabled: true);
  });

  group('PeacePolicy write blocking (default ON)', () {
    test('blocks comments HTTP mutations', () {
      for (final path in [
        Api.replyAdd,
        Api.replyDel,
        Api.replyTop,
        Api.hateReply,
        Api.replySubjectModify,
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isTrue, reason: 'Expected blocked: $path');
        expect(d.category, PeaceCategory.comments);
      }
    });

    test('blocks video danmaku & live chat mutations', () {
      for (final path in [
        Api.shootDanmaku,
        Api.danmakuRecall,
        Api.danmakuEditState,
        Api.sendLiveMsg,
        Api.liveSetSilent,
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isTrue, reason: 'Expected blocked: $path');
        expect(d.category, PeaceCategory.danmakuAndLiveChat);
      }
    });

    test('blocks dynamic publishing, editing, removing, media upload', () {
      for (final path in [
        Api.createDynamic,
        Api.createTextDynamic,
        Api.editDyn,
        Api.removeDynamic,
        Api.setTopDyn,
        Api.rmTopDyn,
        Api.dynPrivatePubSetting,
        Api.uploadBfs,
        Api.uploadImage,
        Api.createVote,
        Api.updateVote,
        Api.createReserve,
        Api.updateReserve,
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isTrue, reason: 'Expected blocked: $path');
        expect(d.category, PeaceCategory.dynamics);
      }
    });

    test('blocks PGC short review writes & dislikes', () {
      for (final path in [
        Api.pgcReviewPost,
        Api.pgcReviewMod,
        Api.pgcReviewDel,
        Api.pgcReviewDislike,
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isTrue, reason: 'Expected blocked: $path');
        expect(d.category, PeaceCategory.pgcReview);
      }
    });

    test('blocks DM send over both gRPC and HTTP, plus share list', () {
      final grpcDm = policy.evaluateRequest(
        method: 'POST',
        path: 'https://app.bilibili.com${GrpcUrl.sendMsg}',
      );
      expect(grpcDm.blocked, isTrue);
      expect(grpcDm.category, PeaceCategory.directMessages);

      final webDm = policy.evaluateRequest(method: 'POST', path: Api.sendMsg);
      expect(webDm.blocked, isTrue);
      expect(webDm.category, PeaceCategory.directMessages);

      final shareList = policy.evaluateRequest(
        method: 'POST',
        path: 'https://app.bilibili.com${GrpcUrl.shareList}',
      );
      expect(shareList.blocked, isTrue);
      expect(shareList.category, PeaceCategory.sharing);
    });

    test('blocks all report endpoints and video dislike', () {
      for (final path in [
        Api.replyReport,
        Api.danmakuReport,
        Api.dynamicReport,
        Api.imMsgReport,
        Api.reportMember,
        Api.liveDmReport,
        Api.superChatReport,
        Api.liveFeedback,
        Api.dislikeVideo,
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isTrue, reason: 'Expected blocked: $path');
        expect(d.category, PeaceCategory.reportAndConflict);
      }
    });

    test('relation/modify allows follow/unfollow/unblock, blocks blacklist/remove-fan', () {
      for (final act in [1, 2, 3, 4, 6]) {
        final d = policy.evaluateRequest(
          method: 'POST',
          path: Api.relationMod,
          data: {'act': act, 'fid': 12345},
        );
        expect(d.blocked, isFalse, reason: 'act=$act should be allowed');
      }
      for (final act in [5, 7]) {
        final d = policy.evaluateRequest(
          method: 'POST',
          path: Api.relationMod,
          data: FormData.fromMap({'act': '$act', 'fid': '12345'}),
        );
        expect(d.blocked, isTrue, reason: 'act=$act should be blocked');
        expect(d.category, PeaceCategory.reportAndConflict);
      }
    });
  });

  group('PeacePolicy preserves read-only & positive personal actions', () {
    test('allows likes, coins, triple, fav, history, toview, voting, danmaku filter, DM read', () {
      for (final path in [
        Api.likeVideo,
        Api.coinVideo,
        Api.ugcTriple,
        Api.pgcTriple,
        Api.favVideo,
        Api.likeReply,
        Api.thumbDynamic,
        Api.pgcReviewLike,
        Api.danmakuLike,
        Api.danmakuFilterAdd,
        Api.danmakuFilterDel,
        Api.doVote,
        Api.dynReserve,
        Api.toViewLater,
        Api.historyReport,
        Api.pgcAdd,
        Api.pgcDel,
        'https://app.bilibili.com${GrpcUrl.syncFetchSessionMsgs}',
        'https://app.bilibili.com${GrpcUrl.sessionMain}',
        'https://app.bilibili.com${GrpcUrl.mainList}',
      ]) {
        final d = policy.evaluateRequest(method: 'POST', path: path);
        expect(d.blocked, isFalse, reason: 'Should remain allowed: $path');
      }
    });

    test('always allows GET requests', () {
      final d = policy.evaluateRequest(method: 'GET', path: Api.replyAdd);
      expect(d.blocked, isFalse);
    });
  });

  group('PeacePolicy temporary unlock, auto-revert & interceptor', () {
    test('temporary unlock allows writes until expiry, then auto-reverts', () {
      final t0 = DateTime.now();
      policy.unlockTemporarily(PeaceAutoRevertDuration.min15, now: t0);
      expect(policy.isPeaceEnabled.value, isFalse);
      expect(
        policy.evaluateRequest(method: 'POST', path: Api.replyAdd).blocked,
        isFalse,
      );

      // Advance past 15-minute expiry
      policy.checkAutoRevert(now: t0.add(const Duration(minutes: 15, seconds: 1)));
      expect(policy.isPeaceEnabled.value, isTrue);
      expect(
        policy.evaluateRequest(method: 'POST', path: Api.replyAdd).blocked,
        isTrue,
      );
    });

    test('category toggle works independently', () {
      policy.setCategoryEnabled(PeaceCategory.comments, false);
      expect(
        policy.evaluateRequest(method: 'POST', path: Api.replyAdd).blocked,
        isFalse,
      );
      expect(
        policy.evaluateRequest(method: 'POST', path: Api.shootDanmaku).blocked,
        isTrue,
      );
    });

    test('PeaceInterceptor rejects blocked request with PeaceBlockedException and logs in memory', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://api.bilibili.com'));
      dio.interceptors.add(const PeaceInterceptor());

      DioException? caught;
      try {
        await dio.post<List<int>>(Api.replyAdd, data: {'message': 'hi'});
      } on DioException catch (e) {
        caught = e;
      }

      expect(caught, isNotNull);
      expect(caught!.type, DioExceptionType.cancel);
      expect(caught.error, isA<PeaceBlockedException>());
      expect(policy.blockedLogs, hasLength(1));
      expect(policy.blockedLogs.first.endpoint, '/x/v2/reply/add');
    });
  });
}
