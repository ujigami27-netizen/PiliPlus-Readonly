import 'package:dio/dio.dart';

/// 只读版：拦截一切「向外输出」的请求。
///
/// 这是最后一道闸门：即使界面上漏了某个入口，
/// 对应的写接口也会在这里被拒绝，请求根本发不出去。
class ReadOnlyInterceptor extends Interceptor {
  const ReadOnlyInterceptor();

  static const String extraKey = 'readonlyBlocked';

  static const String message = '只读版已移除该功能';

  /// 请求路径包含其中任意一项即拦截（只拦写，不拦读）
  static const List<String> blockedPaths = <String>[
    // 评论
    '/x/v2/reply/add',
    '/x/v2/reply/action',
    '/x/v2/reply/hate',
    '/x/v2/reply/del',
    // 弹幕
    '/x/v2/dm/post',
    // 点赞 / 点踩 / 三连
    '/x/v2/view/like',
    '/x/v2/view/dislike',
    '/x/web-interface/archive/like',
    '/pgc/season/episode/like/triple',
    // 动态：点赞、发布、转发
    '/x/dynamic/feed/dyn/thumb',
    '/x/dynamic/feed/create',
    // 关注 / 取关 / 拉黑
    '/x/relation/modify',
    // 私信
    '/web_im/v1/web_im/send_msg',
    // 直播间发言
    '/msg/send',
    // 举报
    '/ajax/report/add',
    '/x/dm/report/add',
    '/x/dynamic/feed/dynamic_report/add',
    '/dMReport/Report',
    // 动态：纯文字发布、图片上传
    '/dynamic_svr/create',
    '/x/dynamic/feed/draw/upload_bfs',
    // 直播间点赞
    '/like/likeReportV3',
    // 音乐点赞
    '/bgm/wish/update',
    // 弹幕点赞 / 撤回
    '/x/v2/dm/thumbup/add',
    '/x/dm/recall',
    // 评论举报 / 置顶
    '/x/v2/reply/report',
    '/x/v2/reply/top',
    // gRPC 私信 / 音频点赞三连（走同一个 dio）
    'ImInterface/SendMsg',
    'Listener/ThumbUp',
    'Listener/TripleLike',
    // 番剧短评发布 / 点赞
    '/pgc/review/short/post',
    '/pgc/review/action/like',
    // 投票（动态/专栏/评论区投票卡）
    '/x/vote/do_vote',
    // 番剧短评点踩
    '/pgc/review/action/dislike',
    // 私信与醒目留言举报
    '/x/bplus/im/report/add',
    '/av/v1/SuperChat/report',
  ];

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final path = options.path;
    for (final p in blockedPaths) {
      if (path.contains(p)) {
        options.extra[extraKey] = true;
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            message: message,
            error: message,
            response: Response(
              requestOptions: options,
              statusCode: 403,
              data: {'code': -403, 'message': message},
            ),
          ),
        );
        return;
      }
    }
    handler.next(options);
  }
}
