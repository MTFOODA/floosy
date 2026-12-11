/// A short reply such as "50" keeps the conversation language. The app locale
/// is only the initial fallback; it must not force the language of the chat.
bool assistantUsesArabic(String text, {required bool fallback}) {
  final ar = RegExp(
    r'[\u0621-\u063A\u0641-\u064A\u066E-\u06D3]+',
  ).allMatches(text).length;
  final en = RegExp(r'[A-Za-z]+').allMatches(text).length;
  if (ar == 0 && en == 0) return fallback;
  return ar == en ? ar > 0 : ar > en;
}
