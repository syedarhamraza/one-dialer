import 'package:dialer/features/keypad/special_codes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('secret codes carry their digits', () {
    expect((specialCode('*#*#4636#*#*') as SecretCode).digits, '4636');
  });

  test('IMEI and SAR are device codes', () {
    expect((specialCode('*#06#') as DeviceCode).isImei, isTrue);
    expect((specialCode('*#07#') as DeviceCode).isImei, isFalse);
  });

  test('*#digits# is a short code (a maker code, or dialled as a network code)', () {
    expect((specialCode('*#800#') as ShortCode).digits, '800');
    expect((specialCode('*#21#') as ShortCode).digits, '21');
  });

  test('numbers and partial codes are dialled', () {
    for (final n in [
      '*123#',
      '*#21',
      '*#80*0#',
      '03001234567',
      '*#06',
      '*#*#4636#*#',
      '#*#06#',
    ]) {
      expect(specialCode(n), isNull, reason: n);
    }
  });
}
