import 'package:dio/dio.dart';

import '../core/constants.dart';

class HttpService {
  HttpService._()
      : dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 20),
            receiveTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(seconds: 20),
            headers: {
              'User-Agent': AppConstants.defaultUserAgent,
              'Accept': '*/*',
            },
            followRedirects: true,
            maxRedirects: 5,
          ),
        );

  static final HttpService instance = HttpService._();

  final Dio dio;

  void setUserAgent(String customUa) {
    final trimmed = customUa.trim();
    dio.options.headers['User-Agent'] =
        trimmed.isEmpty ? AppConstants.defaultUserAgent : trimmed;
  }

  Future<Response<T>> get<T>(
    String url, {
    Map<String, String>? headers,
    ResponseType? responseType,
    CancelToken? cancelToken,
  }) {
    return dio.get<T>(
      url,
      cancelToken: cancelToken,
      options: Options(
        headers: headers,
        responseType: responseType,
      ),
    );
  }
}
