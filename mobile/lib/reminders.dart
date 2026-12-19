import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

const _channel = MethodChannel('finans/files');
const _storage = FlutterSecureStorage();

Future<bool> remindersOn() async => await _storage.read(key: 'reminders') == '1';

/// Bildirim izni verilmediyse false döner ve hatırlatma açılmaz.
Future<bool> setRemindersOn(bool on) async {
  if (on && await _channel.invokeMethod<bool>('requestNotifications') != true) return false;
  await _storage.write(key: 'reminders', value: on ? '1' : '0');
  await syncReminders();
  return true;
}

/// Yaklaşan ödemeleri telefona aktarır; çıkış yapılınca telefondakileri siler.
Future<void> syncReminders() async {
  final token = session.value;
  var items = <Map<String, dynamic>>[];
  if (token != null && await remindersOn()) {
    try {
      final data = await api('GET', '/recurring');
      items = [
        for (final r in data['items'] as List)
          if (r['type'] == 'expense')
            {
              'id': r['id'],
              'text': '${r['note'] == '' ? r['category'] : r['note']}: ${formatTl(r['amount'] as int)}',
              'dates': r['upcoming'],
            },
      ];
    } on ApiException catch (_) {
      return; // Sunucuya ulaşılamazsa telefondaki liste geçerli kalır.
    }
    if (session.value != token) return; // Bu arada çıkış yapıldıysa eski liste geri yazılmasın.
  }
  await _channel.invokeMethod<void>('setReminders', jsonEncode(items));
}
