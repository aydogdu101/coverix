import 'package:cover_frame/strings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every language has every string and its placeholders', () {
    final en = S.table['en']!;
    expect(S.table.length, 16);
    for (final entry in S.table.entries) {
      expect(entry.value.keys.toSet(), en.keys.toSet(), reason: entry.key);
      for (final key in en.keys) {
        final text = entry.value[key]!;
        expect(text.trim(), isNotEmpty, reason: '${entry.key}/$key');
        for (final mark in ['{0}', '{1}']) {
          expect(text.contains(mark), en[key]!.contains(mark), reason: '${entry.key}/$key $mark');
        }
      }
    }
  });

  test('the first supported system language wins, English otherwise', () {
    expect(pickLanguage(['sv', 'de', 'tr']), 'de');
    expect(pickLanguage(['ko']), 'en');
    expect(pickLanguage([]), 'en');
  });

  test('Arabic, Persian and Urdu are right to left', () {
    for (final code in S.table.keys) {
      S.languageForTest = code;
      expect(S.rtl, ['ar', 'fa', 'ur'].contains(code), reason: code);
      expect(S.convertBody('a.wmv', 'a.mkv'), allOf(contains('a.wmv'), contains('a.mkv'), isNot(contains('{'))));
    }
    S.languageForTest = null;
  });
}
