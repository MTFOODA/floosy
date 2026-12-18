import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/widgets/common/bottom_navigation.dart';
import '../../../../routing/app_routes.dart';
import 'investment_home.dart';

class InvestmentQuickActionsFab extends StatefulWidget {
  const InvestmentQuickActionsFab({super.key});
  @override
  State<InvestmentQuickActionsFab> createState() =>
      _InvestmentQuickActionsFabState();
}

class _InvestmentQuickActionsFabState extends State<InvestmentQuickActionsFab> {
  bool _open = false;
  VoidCallback? _removeBackHandler;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _removeBackHandler?.call();
    _removeBackHandler = FloosyBottomNav.installTransientBackHandler(
      context,
      () {
        if (!_open) return false;
        _close();
        return true;
      },
    );
  }

  @override
  void dispose() {
    _removeBackHandler?.call();
    super.dispose();
  }

  void _close() {
    if (_open) setState(() => _open = false);
  }

  void _go(String route) {
    _close();
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    Widget action(String name, String route, bool investment, bool deposit) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: context.fc.elevatedSurface,
            borderRadius: BorderRadius.circular(18),
            elevation: 8,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('quick-action-$name'),
              onTap: () => _go(route),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 168, maxWidth: 230),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FinanceEmblem(
                        investment: investment,
                        deposit: deposit,
                        size: 40,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          l[name],
                          style: TextStyle(
                            color: context.fc.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
    return PopScope(
      canPop: _removeBackHandler != null || !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _removeBackHandler == null) _close();
      },
      child: TapRegion(
        consumeOutsideTaps: _open,
        onTapOutside: (_) => _close(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: _open
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        action('myItems', AppRoutes.items, false, false),
                        action(
                          'investmentCertificates',
                          '${AppRoutes.investments}?kind=certificate',
                          true,
                          false,
                        ),
                        action(
                          'investmentDeposits',
                          '${AppRoutes.investments}?kind=deposit',
                          true,
                          true,
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            FloatingActionButton(
              key: const ValueKey('expand-finance-actions'),
              heroTag: 'finance-actions',
              tooltip:
                  l[_open ? 'investmentCloseActions' : 'investmentOpenActions'],
              backgroundColor: FloosyDesign.cyan,
              foregroundColor: Colors.white,
              onPressed: () {
                FloosyBottomNav.cancelPendingExit(context);
                setState(() => _open = !_open);
              },
              child: AnimatedRotation(
                turns: _open ? .125 : 0,
                duration: const Duration(milliseconds: 180),
                child: const Icon(Icons.add_rounded, size: 32),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
