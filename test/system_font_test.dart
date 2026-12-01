import 'package:flutter_test/flutter_test.dart';
import 'package:dialer/theme/one_ui_theme.dart';

void main() {
  String pick(String? name) {
    OneUITheme.followSystemFont(name);
    return OneUITheme.fontFamily;
  }

  test('OPPO Sans, or no name, uses ColorOS\'s own family', () {
    expect(pick('OPPO Sans'), 'sys-sans-en');
    expect(pick(null), 'sys-sans-en');
    expect(pick(''), 'sys-sans-en');
  });

  test('OPPO Serif uses sys-serif', () {
    expect(pick('OPPO Serif'), 'sys-serif');
  });

  test('a font applied from Themes stays on sans-serif', () {
    expect(pick('Fake Handwriting'), 'sans-serif');
  });
}
