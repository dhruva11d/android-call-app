import 'package:dio/dio.dart';

import '../const/constants.dart';
import '../data_models/error/app_exceptions.dart';
import '../logger/logger.dart';

class DioClient {
  DioClient({required String baseUrl, HttpClientAdapter? adapter, Duration timeout = Constants.httpTimeout})
      : dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: timeout,
          sendTimeout: timeout,
          receiveTimeout: timeout,
          // Error statuses carry a code we want to read, so they are handled in [send].
          validateStatus: (_) => true,
        )) {
    if (adapter != null) dio.httpClientAdapter = adapter;
  }

  final Dio dio;

  /// One request. [url] is a path on the base URL, or a full URL for the media server.
  /// Only the method, path and status are logged: headers and bodies hold secrets.
  Future<Response<dynamic>> send(
    String method,
    String url, {
    Object? body,
    String? token,
    Map<String, dynamic>? query,
  }) async {
    final Response<dynamic> response;
    try {
      response = await dio.request<dynamic>(
        url,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          contentType: body == null ? null : Headers.jsonContentType,
          headers: {if (token != null) 'Authorization': 'Bearer $token'},
        ),
      );
    } on DioException catch (e) {
      Logger.log(tag: LogTag.http, message: '$method ${Uri.parse(url).path} failed: ${e.type.name}');
      throw NetworkException(e.type);
    }
    final status = response.statusCode ?? 0;
    Logger.log(tag: LogTag.http, message: '$method ${response.requestOptions.uri.path} $status');
    if (status >= 400) {
      final data = response.data;
      final map = data is Map<String, dynamic> ? data : const <String, dynamic>{};
      throw ApiException(status, map['error'] as String? ?? 'unknown', map['message'] as String? ?? '');
    }
    return response;
  }
}
