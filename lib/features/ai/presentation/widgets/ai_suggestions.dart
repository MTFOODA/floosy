import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';

/// وصف اقتراح؛ السؤال يُرسل لنفس مسار المساعد الحقيقي ولا يولّد أرقامًا محلية.
class AISuggestion {
  final String title, subtitle, question;
  final IconData icon;
  final Color tint;
  const AISuggestion(
    this.title,
    this.subtitle,
    this.question,
    this.icon,
    this.tint,
  );
}

/// كارت خفيف بعمق وظل ناعم؛ يراعي اتجاه اللغة وأحجام الخطوط.
class AISuggestionCard extends StatelessWidget {
  final AISuggestion suggestion;
  final VoidCallback onTap;
  const AISuggestionCard({
    super.key,
    required this.suggestion,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    return Material(
      color: context.fc.cardSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: context.fc.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          s.tint.withValues(alpha: .12),
                          s.tint.withValues(alpha: .26),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: s.tint.withValues(alpha: .12)),
                      boxShadow: [
                        BoxShadow(
                          color: s.tint.withValues(alpha: .12),
                          blurRadius: 5,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Icon(s.icon, color: s.tint, size: 21),
                  ),
                  const Spacer(),
                  Icon(
                    Directionality.of(context) == TextDirection.rtl
                        ? Icons.north_west
                        : Icons.north_east,
                    size: 15,
                    color: context.fc.textMuted,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                s.title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.fc.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                s.subtitle,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: context.fc.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ترحيب مستوحى من المرجع مع شبكة مرنة داخل المنطقة القابلة للتمرير.
class AIWelcomeContent extends StatelessWidget {
  final ValueChanged<String> onQuestion;
  const AIWelcomeContent({super.key, required this.onQuestion});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final suggestions = [
      AISuggestion(
        l['aiSuggestBalance'],
        l['aiSuggestBalanceHint'],
        l['aiQuickBalances'],
        Icons.account_balance_wallet_outlined,
        const Color(0xFF32CBB5),
      ),
      AISuggestion(
        l['aiSuggestAnalysis'],
        l['aiSuggestAnalysisHint'],
        l['aiQuickMonth'],
        Icons.bar_chart_rounded,
        const Color(0xFF6F9DF4),
      ),
      AISuggestion(
        l['aiSuggestCategories'],
        l['aiSuggestCategoriesHint'],
        l['aiQuestionCategories'],
        Icons.donut_small_rounded,
        const Color(0xFFE07EAA),
      ),
      AISuggestion(
        l['aiSuggestRecent'],
        l['aiSuggestRecentHint'],
        l['aiQuestionRecent'],
        Icons.receipt_long_outlined,
        const Color(0xFF41BD99),
      ),
      AISuggestion(
        l['aiSuggestSaving'],
        l['aiSuggestSavingHint'],
        l['aiQuickPlan'],
        Icons.savings_outlined,
        const Color(0xFFE2AF59),
      ),
      AISuggestion(
        l['aiSuggestCompare'],
        l['aiSuggestCompareHint'],
        l['aiQuestionCompare'],
        Icons.trending_up_rounded,
        const Color(0xFF9988E0),
      ),
    ];
    return SingleChildScrollView(
      key: const ValueKey('assistant-welcome-scroll'),
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: FloosyDesign.primaryPurple.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: FloosyDesign.primaryPurple.withValues(alpha: .2),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 13,
                  color: FloosyDesign.primaryPurple,
                ),
                const SizedBox(width: 6),
                Text(
                  l['aiIntelligence'],
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .8,
                    color: FloosyDesign.primaryPurple,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            l['aiWelcomeHeadline'],
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 25,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: context.fc.textPrimary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            l['aiWelcomeAccent'],
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 25,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: FloosyDesign.primaryPurple,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l['aiWelcomeSubtitle'],
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: context.fc.textSecondary,
            ),
          ),
          const SizedBox(height: 25),
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_outlined,
                size: 17,
                color: FloosyDesign.primaryPurple,
              ),
              const SizedBox(width: 8),
              Text(
                l['aiTryAsking'],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.fc.textSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Divider(color: context.fc.borderSubtle)),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (_, box) {
              final columns = box.maxWidth > 650 ? 3 : 2;
              return Column(
                children: [
                  for (
                    var row = 0;
                    row < (suggestions.length / columns).ceil();
                    row++
                  )
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var col = 0; col < columns; col++) ...[
                            if (col > 0) const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: AISuggestionCard(
                                  suggestion: suggestions[row * columns + col],
                                  onTap: () => onQuestion(
                                    suggestions[row * columns + col].question,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// اقتراحات متابعة مختصرة بعد الرد؛ إضافة المعاملة والعنصر تظل متاحة دائمًا.
class AISuggestionList extends StatelessWidget {
  final List<String> questions;
  final ValueChanged<String> onQuestion;
  const AISuggestionList({
    super.key,
    required this.questions,
    required this.onQuestion,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 28 + MediaQuery.textScalerOf(context).scale(16),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: questions.length,
      separatorBuilder: (_, __) => const SizedBox(width: 8),
      itemBuilder: (_, i) => ActionChip(
        avatar: Icon(
          i == 0
              ? Icons.add_box_outlined
              : i == 1
              ? Icons.add_card_outlined
              : Icons.auto_awesome_outlined,
          size: 15,
          color: FloosyDesign.primaryPurple,
        ),
        side: BorderSide(color: context.fc.borderSubtle),
        backgroundColor: context.fc.primarySurface,
        label: Text(
          questions[i],
          style: TextStyle(fontSize: 12, color: context.fc.textSecondary),
        ),
        onPressed: () => onQuestion(questions[i]),
      ),
    ),
  );
}
