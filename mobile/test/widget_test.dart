import 'package:finans/api.dart';
import 'package:finans/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseTl', () {
    expect(parseTl('150'), 15000);
    expect(parseTl('12,5'), 1250);
    expect(parseTl('12.50'), 1250);
    expect(parseTl('1.234'), 123400);
    expect(parseTl('1.234,56'), 123456);
    for (final bad in ['', '0', '-5', 'abc', '1,234', '1.23.4']) {
      expect(parseTl(bad), isNull, reason: bad);
    }
  });

  test('formatTl', () {
    expect(formatTl(1245050), '12.450,50 TL');
    expect(formatTl(-5), '-0,05 TL');
    expect(formatTl(100000000), '1.000.000,00 TL');
  });

  test('dayTitle', () {
    final now = DateTime(2026, 1, 1, 15);
    expect(dayTitle('2026-01-01', now), 'Bugün');
    expect(dayTitle('2025-12-31', now), 'Dün');
    expect(dayTitle('2025-12-30', now), '30 Aralık 2025');
  });
}
