import Foundation

/// Intake screening only. The existing financial parser still validates bank,
/// amount, currency, direction and duplicate identity before a ledger write.
enum BankMessageFilter {
  enum Decision: String { case candidate, verification, promotion, unrelated }
  private static func matches(_ expression: String, _ text: String) -> Bool {
    text.range(of: expression, options: [.regularExpression, .caseInsensitive]) != nil
  }
  static func decision(_ body: String) -> Decision {
    let text = body.replacingOccurrences(of: "[\\u064B-\\u065F\\u0640]", with: "", options: .regularExpression)
      .replacingOccurrences(of: "[أإآ]", with: "ا", options: .regularExpression)
    if matches(#"\botp\b|one[ -]?time (?:password|passcode|code)|verification code|security code|authentication code|رمز\s+(?:ال)?(?:تحقق|تاكيد)|كود\s+(?:ال)?(?:تحقق|تاكيد)|كلمة\s+(?:ال)?مرور|لا\s+تشارك\s+(?:ال)?(?:رمز|كود)"#, text) {
      return .verification
    }
    let transaction = matches(#"\b(?:purchased?|debited|credited|withdrawn|paid|charged|transferred|received|payment (?:of|for|to|received|successful)|transaction (?:of|at|approved|completed))\b|(?:تم|عملية)\s+(?:شراء|خصم|ايداع|سحب|سداد|دفع|تحويل|استلام)|(?:استخدام|استخدمت)\s+(?:بطاق|كارت)|تم\s+اضافة|تم\s+إضافة"#, text)
    let offer = matches(#"\b(?:offer|discount|promo(?:tion)?|win|prize|apply now|cashback offer)\b|عرض|عروض|خصومات|اربح|خصم\s+حتي|خصم\s+حتى"#, text)
    if offer && !transaction { return .promotion }
    let currency = matches(#"\b(?:EGP|USD|EUR|GBP|SAR|AED|KWD|LE)\b|L\.E\.?|ج\s*\.\s*م\.?|جنيه|دولار|ريال|درهم"#, text)
    let amount = matches(#"\p{Nd}+(?:[.,٬٫]\p{Nd}+)*"#, text)
    if amount && (currency || transaction) { return .candidate }
    return .unrelated
  }
}
