import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// PiliPeace 和平模式网络拦截器。
///
/// 当 [ReadOnlyPolicy.isPeaceMode] 为 true 时，拦截一切不符合当前策略的对外写请求，
/// 并记录到内存诊断日志；关闭和平模式时自动透明放行，恢复 100% 原版行为。
class ReadOnlyInterceptor extends Interceptor {
  const ReadOnlyInterceptor();

  static const String extraKey = 'readonlyBlocked';

  static const String message = ReadOnlyPolicy.blockedMessage;

  static List<String> get blockedPaths => ReadOnlyPolicy.effectiveBlockedPaths;

  /// 判断给定路径（及可选请求参数）是否命中只读拦截规则
  static bool isBlockedPath(
    String rawPath, {
    Object? data,
    Map<String, dynamic>? queryParameters,
  }) => ReadOnlyPolicy.isBlockedPath(
    rawPath,
    data: data,
    queryParameters: queryParameters,
  );

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (!ReadOnlyPolicy.isPeaceMode) {
      handler.next(options);
      return;
    }
    final uriPath = options.uri.path;
    final matched =
        ReadOnlyPolicy.matchBlockedRule(
          options.path,
          data: options.data,
          queryParameters: options.queryParameters,
        ) ??
        (uriPath != options.path
            ? ReadOnlyPolicy.matchBlockedRule(
                uriPath,
                data: options.data,
                queryParameters: options.queryParameters,
              )
            : null);

    if (matched != null) {
      ReadOnlyPolicy.recordBlocked(
        method: options.method,
        path: ReadOnlyPolicy.normalizePath(options.uri.path),
        rule: matched,
      );
      if (kDebugMode) {
        debugPrint(
          '[PiliPeace][${matched.id}] Blocked ${options.method} ${options.uri}',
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
