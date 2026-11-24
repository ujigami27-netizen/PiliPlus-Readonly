import 'package:PiliPlus/common/readonly_policy.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// 只读版：拦截一切「向外输出」的请求。
///
/// 这是最后一道闸门：即使界面上漏了某个入口，
/// 对应的写接口也会在这里被拒绝，请求根本发不出去。
/// 全部拦截规则与能力开关统一维护在 [ReadOnlyPolicy] 中。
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
    final matched =
        ReadOnlyPolicy.matchBlockedRule(
          options.path,
          data: options.data,
          queryParameters: options.queryParameters,
        ) ??
        ReadOnlyPolicy.matchBlockedRule(
          options.uri.path,
          data: options.data,
          queryParameters: options.queryParameters,
        );

    if (matched != null) {
      if (kDebugMode) {
        debugPrint(
          '[ReadOnlyInterceptor][${matched.id}] Blocked ${options.method} ${options.uri}',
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
