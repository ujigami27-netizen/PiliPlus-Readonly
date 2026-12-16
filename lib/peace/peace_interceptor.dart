import 'package:PiliPlus/peace/peace_policy.dart';
import 'package:dio/dio.dart';

/// Domain exception attached to [DioException.error] when [PeaceInterceptor]
/// blocks an outgoing write request (HTTP or gRPC).
class PeaceBlockedException implements Exception {
  const PeaceBlockedException({
    required this.category,
    required this.endpoint,
    required this.message,
  });

  final PeaceCategory category;
  final String endpoint;
  final String message;

  @override
  String toString() => message;
}

/// Network-layer safety net installed ahead of [RetryInterceptor] and
/// [AccountManager] on the shared [Request.dio] client.
///
/// Because both REST HTTP and gRPC (`GrpcReq.request`) go through [Request.dio],
/// this single interceptor guarantees zero write packets leave the device while
/// avoiding retries, WBI signing overhead, and `Response<Uint8List>` cast errors.
class PeaceInterceptor extends Interceptor {
  const PeaceInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final decision = PeacePolicy.instance.evaluateRequest(
      method: options.method,
      path: options.path,
      queryParameters: options.queryParameters,
      data: options.data,
    );

    if (!decision.blocked) {
      return handler.next(options);
    }

    final category = decision.category!;
    final endpoint = PeacePolicy.normalizePath(options.path);
    PeacePolicy.instance.recordBlock(
      category: category,
      method: options.method.toUpperCase(),
      endpoint: endpoint,
      reason: decision.reason,
    );

    return handler.reject(
      DioException(
        requestOptions: options,
        type: DioExceptionType.cancel,
        error: PeaceBlockedException(
          category: category,
          endpoint: endpoint,
          message: decision.reason,
        ),
        message: decision.reason,
      ),
      true,
    );
  }
}
