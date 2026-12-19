import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const categories = ['Market', 'Fatura', 'Ulaşım', 'Yeme-İçme', 'Eğlence', 'Diğer'];

// 10.0.2.2, Android emülatöründen bilgisayarın kendisidir.
const _baseUrl = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:8000');
const _storage = FlutterSecureStorage();

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Oturum anahtarı; null ise giriş ekranı gösterilir.
final session = ValueNotifier<String?>(null);

Future<void> loadSession() async => session.value = await _storage.read(key: 'token');

Future<void> _setSession(String? token) async {
  if (token == null) {
    await _storage.delete(key: 'token');
  } else {
    await _storage.write(key: 'token', value: token);
  }
  session.value = token;
}

Future<dynamic> api(String method, String path, [Map<String, dynamic>? body]) async {
  final request = http.Request(method, Uri.parse('$_baseUrl$path'));
  final token = session.value;
  if (token != null) request.headers['Authorization'] = 'Bearer $token';
  if (body != null) {
    request.headers['Content-Type'] = 'application/json';
    request.body = jsonEncode(body);
  }
  final int status;
  final String text;
  try {
    final response = await http.Response.fromStream(await request.send()).timeout(const Duration(seconds: 15));
    status = response.statusCode;
    text = utf8.decode(response.bodyBytes);
  } catch (_) {
    throw ApiException('Sunucuya ulaşılamadı');
  }
  if (status < 300) return text.isEmpty ? null : jsonDecode(text);
  if (status == 401 && token != null) await _setSession(null);
  Object? detail;
  try {
    detail = (jsonDecode(text) as Map)['detail'];
  } catch (_) {}
  throw ApiException(detail is String ? detail : 'İşlem yapılamadı, bilgileri kontrol edin');
}

Future<void> signIn(String path, Map<String, dynamic> body) async =>
    _setSession((await api('POST', path, body))['token'] as String);

Future<void> signOut() async {
  try {
    await api('POST', '/logout');
  } on ApiException catch (_) {
    // Sunucu kapalıyken de cihazdan çıkış yapılabilsin.
  }
  await _setSession(null);
}

/// 1245050 -> "12.450,50 TL"
String formatTl(int kurus) {
  final abs = kurus.abs();
  final lira = (abs ~/ 100).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '.');
  return '${kurus < 0 ? '-' : ''}$lira,${(abs % 100).toString().padLeft(2, '0')} TL';
}

/// "1.234,56", "1.234", "12.5" ve "12,5" kabul edilir; geçersizse null.
int? parseTl(String input) {
  var s = input.trim();
  if (RegExp(r'^\d{1,3}(\.\d{3})+(,\d{1,2})?$').hasMatch(s)) s = s.replaceAll('.', '');
  final match = RegExp(r'^(\d{1,9})(?:[.,](\d{1,2}))?$').firstMatch(s);
  if (match == null) return null;
  final kurus = int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return kurus > 0 ? kurus : null;
}
