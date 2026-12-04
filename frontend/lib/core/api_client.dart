import 'dart:convert';

import 'package:flutter/foundation.dart';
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

  Uri _uri(String path) {
    if (kIsWeb) {
      final origin = Uri.base.origin;
      if (origin.isNotEmpty && origin != 'null') return Uri.parse('$origin$path');
    }
    final root = baseUrl.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$root$path');
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    final uri = _uri(path);
    try {
      return _decode(await http.get(uri).timeout(const Duration(seconds: 30)));
    } catch (error) {
      if (error is ApiException) rethrow;
      throw ApiException('The workstation could not reach $uri.');
    }
  }

  Future<Map<String, dynamic>> postJson(String path, [Map<String, dynamic>? body]) async {
    final uri = _uri(path);
    try {
      return _decode(
        await http
            .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 60)),
      );
    } catch (error) {
      if (error is ApiException) rethrow;
      throw ApiException('The workstation could not reach $uri.');
    }
  }

  Future<Map<String, dynamic>> putJson(String path, Map<String, dynamic> body) async {
    final uri = _uri(path);
    try {
      return _decode(
        await http.put(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body)).timeout(const Duration(seconds: 30)),
      );
    } catch (error) {
      if (error is ApiException) rethrow;
      throw ApiException('The workstation could not reach $uri.');
    }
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
