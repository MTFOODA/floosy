import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Arabic and English have every UI key and identical parameter contracts',
    () {
      final ar =
          jsonDecode(File('assets/translations/app_ar.arb').readAsStringSync())
              as Map<String, dynamic>;
      final en =
          jsonDecode(File('assets/translations/app_en.arb').readAsStringSync())
              as Map<String, dynamic>;
      final keys = en.keys.where((k) => !k.startsWith('@')).toSet();
      expect(ar.keys.where((k) => !k.startsWith('@')).toSet(), keys);
      final parameter = RegExp(r'\{(\w+)\}');
      for (final key in keys) {
        expect(ar[key], isA<String>(), reason: key);
        expect((ar[key] as String).trim(), isNotEmpty, reason: key);
        expect((en[key] as String).trim(), isNotEmpty, reason: key);
        expect(
          parameter.allMatches(ar[key] as String).map((m) => m[1]).toSet(),
          parameter.allMatches(en[key] as String).map((m) => m[1]).toSet(),
          reason: key,
        );
      }
      final literal = RegExp(
        r'''\b(?:l|_l|loc|localizations)\[['"]([A-Za-z][A-Za-z0-9_]*)['"]\]''',
      );
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart') ||
            file.path.endsWith('.g.dart') ||
            file.path.endsWith('.freezed.dart')) {
          continue;
        }
        for (final match in literal.allMatches(file.readAsStringSync())) {
          expect(keys, contains(match[1]), reason: '${file.path}: ${match[1]}');
        }
      }
    },
  );
}
