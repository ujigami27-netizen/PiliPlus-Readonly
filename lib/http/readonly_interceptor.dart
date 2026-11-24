import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// 只读版：拦截一切「向外输出」的请求。
///
/// 这是最后一道闸门：即使界面上漏了某个入口，
/// 对应的写接口也会在这里被拒绝，请求根本发不出去。
///
/// 口径（v4）：
/// - 保留：点赞、点踩、收藏、三连、投币（含投币同时点赞）、投票、本地屏蔽、
///   推荐流「不感兴趣」、稍后再看、历史、搜索；
/// - 只读：私信（能看不能发）；
/// - 拦截：发评论、发弹幕、关注/拉黑、分享、发布动态及其附带项、
///   举报、发私信。
class ReadOnlyInterceptor extends Interceptor {
  const ReadOnlyInterceptor();

  static const String extraKey = 'readonlyBlocked';

  static const String message = '只读版已移除该功能';

  /// 请求路径包含其中任意一项即拦截（只拦对外输出，不拦浏览与点赞收藏）
  static const List<String> blockedPaths = <String>[
    // ---- 评论：发表 / 删除 / 举报 / 置顶 ----
    // 注意：评论的点赞 / 点踩（/x/v2/reply/action、/hate）按口径保留，不拦
    '/x/v2/reply/add',
    '/x/v2/reply/del',
    '/x/v2/reply/report',
    '/x/v2/reply/top',
    '/x/v2/reply/subject/modify',
    // ---- 弹幕：发送 / 撤回 / 举报 ----
    // 弹幕点赞（/x/v2/dm/thumbup/add）保留
    '/x/v2/dm/post',
    '/x/dm/recall',
    '/x/dm/report/add',
    // ---- 关注 / 拉黑 / 特别关注 ----
    '/x/relation/modify',
    '/x/relation/tag/special/add',
    '/x/relation/tag/special/del',
    // ---- 私信：发送与举报 ----
    '/web_im/v1/web_im/send_msg',
    'ImInterface/SendMsg',
    '/x/bplus/im/report/add',
    // ---- 直播：发言 / 举报 ----
    // 直播间点赞（/like/likeReportV3）保留
    '/msg/send',
    '/dMReport/Report',
    '/av/v1/SuperChat/report',
    // ---- 举报用户 ----
    '/ajax/report/add',
    // ---- 动态：发布 / 转发 / 编辑 / 删除 / 置顶 / 可见范围 / 图片上传 / 举报 ----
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
    // ---- 番剧短评：发表 / 编辑 / 删除 ----
    // 番剧短评的点赞 / 点踩、番剧三连保留
    '/pgc/review/short/post',
    '/pgc/review/short/modify',
    '/pgc/review/short/del',
    // ---- 投票：只允许投票本身，不允许发起 / 修改 ----
    '/x/vote/create',
    '/x/vote/update',
    // ---- 直播预约：只允许观众预约，不允许创建 / 修改（主播侧） ----
    '/x/new-reserve/up/reserve/create',
    '/x/new-reserve/up/reserve/update',
  ];

  /// 判断给定路径是否命中只读拦截规则（自动剥离 query 参数）
  static bool isBlockedPath(String rawPath) {
    final normalized = Uri.tryParse(rawPath)?.path ?? rawPath.split('?').first;
    for (final p in blockedPaths) {
      if (normalized.contains(p)) {
        return true;
      }
    }
    return false;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (isBlockedPath(options.path) || isBlockedPath(options.uri.path)) {
      if (kDebugMode) {
        debugPrint(
          '[ReadOnlyInterceptor] Blocked ${options.method} ${options.uri}',
        );
      }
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
    handler.next(options);
  }
}
