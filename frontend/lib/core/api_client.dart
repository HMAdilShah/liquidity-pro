import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

class LiquidityApi {
  LiquidityApi(this.baseUrl);

  final String baseUrl;

  Future<Map<String, dynamic>> getJson(String path) async {
    return _decode(await http.get(Uri.parse('$baseUrl$path')).timeout(const Duration(seconds: 30)));
  }

  Future<Map<String, dynamic>> postJson(String path, [Map<String, dynamic>? body]) async {
    return _decode(
      await http
          .post(
            Uri.parse('$baseUrl$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body ?? {}),
          )
          .timeout(const Duration(seconds: 60)),
    );
  }

  Future<Map<String, dynamic>> putJson(String path, Map<String, dynamic> body) async {
    return _decode(
      await http
          .put(
            Uri.parse('$baseUrl$path'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30)),
    );
  }

  Map<String, dynamic> _decode(http.Response response) {
    final decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
    if (response.statusCode >= 400) {
      final detail = decoded is Map ? decoded['detail'] : null;
      throw ApiException(detail?.toString() ?? 'The backend returned HTTP ${response.statusCode}.');
    }
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw ApiException('The backend returned an unexpected payload.');
  }
}
