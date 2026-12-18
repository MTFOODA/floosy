import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../domain/entities/investment.dart';
import '../../../../routing/app_routes.dart';
import '../../../dashboard/presentation/cubit/finance_cubit.dart';
import '../cubit/investments_cubit.dart';

class FinanceEmblem extends StatelessWidget {
  final bool investment;
  final double size;
  final bool deposit;
  const FinanceEmblem({
    super.key,
    required this.investment,
    this.size = 56,
    this.deposit = false,
  });
  @override
  Widget build(BuildContext context) {
    final colors = investment
        ? deposit
              ? const [Color(0xFF8FDDFF), Color(0xFF2475B5)]
              : const [Color(0xFFF7DB8A), Color(0xFFB57924)]
        : const [Color(0xFF65F0D5), Color(0xFF08778C)];
    final icon = investment
        ? deposit
              ? Icons.savings_rounded
              : Icons.account_balance_rounded
        : Icons.shopping_bag_rounded;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 5,
            right: 2,
            top: 7,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.last.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(size * .27),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 5,
            top: 0,
            bottom: 6,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
                borderRadius: BorderRadius.circular(size * .27),
                border: Border.all(color: Colors.white.withValues(alpha: .45)),
                boxShadow: [
                  BoxShadow(
                    color: colors.last.withValues(alpha: .25),
                    blurRadius: 16,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Transform.translate(
                    offset: const Offset(1, 3),
                    child: Icon(
                      icon,
                      size: size * .59,
                      color: colors.last.withValues(alpha: .7),
                    ),
                  ),
                  Icon(
                    icon,
                    size: size * .59,
                    color: Colors.white.withValues(alpha: .95),
                  ),
                  Positioned(
                    top: 5,
                    left: 7,
                    child: Container(
                      width: size * .28,
                      height: 3,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .55),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (investment)
            Positioned(
              right: -1,
              bottom: 0,
              child: Container(
                width: size * .32,
                height: size * .32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: colors),
                  border: Border.all(color: const Color(0xFFFAEDC2), width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      offset: Offset(0, 2),
                      blurRadius: 3,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.trending_up,
                  size: size * .21,
                  color: const Color(0xFF66410A),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class InvestmentHomeSection extends StatelessWidget {
  const InvestmentHomeSection({super.key});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context),
        snapshot =
            context.watch<InvestmentsCubit>().state.value ??
            const InvestmentSnapshot();
    final card = context.watch<FinanceCubit>().state.value?.card;
    final plans = snapshot.forCard(card?.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l['investmentsTitle'],
                style: context.fc.sectionTitle,
              ),
            ),
            TextButton(
              onPressed: () => context.push(AppRoutes.investments),
              child: Text(l['seeAll']),
            ),
          ],
        ),
        if (plans.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              l['investmentHomeEmpty'],
              style: TextStyle(color: context.fc.textMuted),
            ),
          ),
        if (plans.isNotEmpty)
          SizedBox(
            height: 188,
            child: ListView.separated(
              key: const ValueKey('investment-home-list'),
              scrollDirection: Axis.horizontal,
              itemCount: plans.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final p = plans[index];
                final next = snapshot.returns
                    .where((r) => r.planId == p.id && r.status == 'pending')
                    .firstOrNull;
                return SizedBox(
                  width: 244,
                  child: Material(
                    color: context.fc.cardSurface,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => context.push(AppRoutes.investments),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                FinanceEmblem(
                                  investment: true,
                                  size: 40,
                                  deposit: p.kind == InvestmentKind.deposit,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    p.displayName(l.isArabic),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: context.fc.textPrimary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l['investmentExpectedReturn'],
                              style: TextStyle(
                                color: context.fc.textMuted,
                                fontSize: 11,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(
                                formatMoney(
                                  p.returnMinor,
                                  symbol: l.currencySymbol('EGP'),
                                ),
                                style: const TextStyle(
                                  color: FloosyDesign.positive,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Text(
                              next == null
                                  ? l['investmentNothingDue']
                                  : '${l['investmentUpcoming']}: ${next.due.toLocal().year}/${next.due.toLocal().month}/${next.due.toLocal().day}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.fc.textSecondary,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
