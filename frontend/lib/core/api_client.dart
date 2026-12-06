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
      // Honor <base href> (e.g. /liquidity-pro-webapp/ on GitHub Pages).
      final relative = path.startsWith('/') ? path.substring(1) : path;
      final resolved = Uri.base.resolve(relative);
      if (resolved.origin.isNotEmpty && resolved.origin != 'null') return resolved;
    }
    final root = baseUrl.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$root$path');
  }

  Future<Map<String, dynamic>> getJson(String path, {Duration timeout = const Duration(seconds: 120)}) async {
    final uri = _uri(path);
    try {
      return _decode(await http.get(uri).timeout(timeout), uri);
    } on ApiException {
      rethrow;
    } catch (error) {
      throw ApiException('The workstation could not reach $uri.');
    }
  }

  Future<Map<String, dynamic>> postJson(String path, [Map<String, dynamic>? body]) async {
    final uri = _uri(path);
    try {
      return _decode(
        await http
            .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 90)),
        uri,
      );
    } on ApiException {
      rethrow;
    } catch (error) {
      throw ApiException('The workstation could not reach $uri.');
    }
  }

  Future<Map<String, dynamic>> putJson(String path, Map<String, dynamic> body) async {
    final uri = _uri(path);
    try {
      return _decode(
        await http.put(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body)).timeout(const Duration(seconds: 45)),
        uri,
      );
    } on ApiException {
      rethrow;
    } catch (error) {
      throw ApiException('The workstation could not reach $uri.');
    }
  }

  Map<String, dynamic> _decode(http.Response response, Uri uri) {
    final raw = response.body;
    final trimmed = raw.trimLeft();
    if (trimmed.startsWith('<!DOCTYPE') || trimmed.startsWith('<html') || trimmed.startsWith('<HTML')) {
      throw ApiException(
        response.statusCode == 401 || response.statusCode == 403
            ? 'Sign in again to open LiquidityPro, then reload this desk.'
            : 'The API returned a web page instead of prices for $uri. Reload and stay signed in.',
      );
    }
    dynamic decoded;
    try {
      decoded = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
    } catch (_) {
      throw ApiException('The backend returned a non-JSON response for $uri (HTTP ${response.statusCode}).');
    }
    if (response.statusCode >= 400) {
      final detail = decoded is Map ? decoded['detail'] : null;
      throw ApiException(detail?.toString() ?? 'The backend returned HTTP ${response.statusCode}.');
    }
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw ApiException('The backend returned an unexpected payload.');
  }
}
