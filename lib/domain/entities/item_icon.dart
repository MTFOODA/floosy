/// Stable language-neutral icon keys; names remain in the device's local vault.
String itemIconForName(String name, {String? nameAr, String? preferred}) {
  if (preferred != null &&
      preferred.isNotEmpty &&
      !{'shopping_bag', 'shopping_cart', 'item', 'auto'}.contains(preferred)) {
    return preferred;
  }
  final text = '$name ${nameAr ?? ''}'
      .toLowerCase()
      .replaceAll(RegExp(r'[\u064B-\u065F\u0640]'), '')
      .replaceAll(RegExp('[أإآ]'), 'ا')
      .replaceAll('ى', 'ي');
  const groups = <String, List<String>>{
    'coffee': [
      'coffee',
      'espresso',
      'latte',
      'cappuccino',
      'قهو',
      'نسكافيه',
      'كابتشينو',
    ],
    'tea': ['tea', 'شاي'],
    'internet': [
      'internet',
      'wifi',
      'wi-fi',
      'broadband',
      'انترنت',
      'واي فاي',
      'نت منزلي',
    ],
    'phone': [
      'phone',
      'mobile',
      'recharge',
      'موبايل',
      'هاتف',
      'رصيد',
      'اتصالات',
    ],
    'electricity': ['electric', 'كهرب'],
    'fuel': ['fuel', 'petrol', 'gasoline', 'بنزين', 'وقود'],
    'transport': [
      'uber',
      'taxi',
      'bus',
      'metro',
      'train',
      'transport',
      'مواصلات',
      'اوبر',
      'تاكسي',
      'مترو',
      'باص',
      'قطار',
    ],
    'car': [
      'car',
      'parking',
      'سياره',
      'سيارة',
      'ركنه',
      'ركنة',
      'صيانه',
      'صيانة',
    ],
    'water': ['water', 'مياه', 'ماء', 'ميه'],
    'food': [
      'food',
      'meal',
      'breakfast',
      'lunch',
      'dinner',
      'pizza',
      'burger',
      'restaurant',
      'اكل',
      'فطار',
      'افطار',
      'غدا',
      'عشا',
      'مطعم',
      'بيتزا',
      'ساندوتش',
    ],
    'groceries': [
      'grocery',
      'groceries',
      'supermarket',
      'bread',
      'milk',
      'سوبرماركت',
      'بقال',
      'خضار',
      'فاكه',
      'عيش',
      'خبز',
      'لبن',
    ],
    'health': [
      'medicine',
      'pharmacy',
      'doctor',
      'health',
      'دواء',
      'ادويه',
      'صيدلي',
      'دكتور',
      'طبيب',
      'علاج',
    ],
    'home': ['rent', 'home', 'housing', 'ايجار', 'منزل', 'شقه', 'شقة'],
    'clothes': [
      'clothes',
      'clothing',
      'shirt',
      'shoes',
      'ملابس',
      'هدوم',
      'حذاء',
      'جزمه',
      'جزمة',
    ],
    'education': [
      'school',
      'course',
      'book',
      'education',
      'مدرس',
      'كورس',
      'كتاب',
      'تعليم',
      'جامع',
    ],
    'fitness': ['gym', 'fitness', 'sport', 'جيم', 'رياض'],
    'subscription': [
      'netflix',
      'spotify',
      'youtube',
      'subscription',
      'اشتراك',
      'نتفليكس',
      'سبوتيفاي',
    ],
    'gift': [
      'gift',
      'charity',
      'donation',
      'هديه',
      'هدية',
      'تبرع',
      'صدقه',
      'صدقة',
      'زكاه',
      'زكاة',
    ],
    'pets': ['pet', 'cat', 'dog', 'قطط', 'قطه', 'قطة', 'كلب'],
  };
  for (final entry in groups.entries) {
    if (entry.value.any(
      (word) => RegExp('[a-z]').hasMatch(word)
          ? RegExp(
              '(?:^|[^a-z])${RegExp.escape(word)}(?:s|es)?(?:[^a-z]|\$)',
            ).hasMatch(text)
          : text.contains(word),
    )) {
      return entry.key;
    }
  }
  return 'shopping_bag';
}
