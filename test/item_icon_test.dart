import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/domain/entities/item_icon.dart';

void main() {
  test(
    'names select meaningful icons in Arabic and English without substring collisions',
    () {
      for (final value in {
        'قَهْوَة': 'coffee',
        'Coffee test': 'coffee',
        'شاى': 'tea',
        'اشتراك الإنترنت': 'internet',
        'Internet subscription': 'internet',
        'فطار': 'food',
        'بنزين': 'fuel',
        'مواصلات': 'transport',
        'فاتورة كهرباء': 'electricity',
        'دواء': 'health',
        'School books': 'education',
        'تبرع': 'gift',
        'Car service': 'car',
      }.entries) {
        expect(itemIconForName(value.key), value.value, reason: value.key);
      }
      expect(itemIconForName('Team meeting'), 'shopping_bag');
      expect(itemIconForName('A category'), 'shopping_bag');
      expect(
        itemIconForName('Item', nameAr: 'قهوة', preferred: 'shopping_bag'),
        'coffee',
      );
      expect(itemIconForName('Coffee', preferred: 'gift'), 'gift');
    },
  );
}
