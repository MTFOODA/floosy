import 'keyboard_aware_padding.dart';
import 'dart:ui';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_design_system.dart';
import '../../localization/app_localizations.dart';
import '../../../routing/app_routes.dart';
import 'floosy_ai_avatar.dart';

/// Premium bottom navigation shared across all main screens.
/// 5 items: AI Agent, Transactions, Home (center), Analysis, Settings.
class FloosyBottomNav extends StatefulWidget {
  static void cancelPendingExit(BuildContext context) {
    final state = context.findAncestorStateOfType<_FloosyBottomNavState>();
    state?._exitTimer?.cancel();
    if (state != null) state._exitTimer = null;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  }

  static VoidCallback? installTransientBackHandler(
    BuildContext context,
    bool Function() handler,
  ) {
    final state = context.findAncestorStateOfType<_FloosyBottomNavState>();
    if (state == null) return null;
    state._dismissTransient = handler;
    return () {
      if (identical(state._dismissTransient, handler)) {
        state._dismissTransient = null;
      }
    };
  }

  final Widget child;
  const FloosyBottomNav({super.key, required this.child});

  @override
  State<FloosyBottomNav> createState() => _FloosyBottomNavState();
}

class _FloosyBottomNavState extends State<FloosyBottomNav> {
  int _currentIndex = 2;
  final _tabHistory = <String>[AppRoutes.dashboard];
  String? _lastTab, _backTarget;
  Timer? _exitTimer;
  bool Function()? _dismissTransient;
  @override
  void dispose() {
    _exitTimer?.cancel();
    super.dispose();
  }

  void _observeTab(String location) {
    if (!_routes.contains(location) || location == _lastTab) return;
    _lastTab = location;
    _exitTimer?.cancel();
    _exitTimer = null;
    if (location == _backTarget) {
      _backTarget = null;
      return;
    }
    if (location == AppRoutes.dashboard) {
      _tabHistory
        ..clear()
        ..add(location);
    } else {
      _tabHistory.add(location);
    }
  }

  void _back(String location) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (_dismissTransient?.call() == true) {
      _exitTimer?.cancel();
      _exitTimer = null;
      return;
    }
    if (location != AppRoutes.dashboard) {
      if (_tabHistory.length > 1) _tabHistory.removeLast();
      final target = _tabHistory.isEmpty
          ? AppRoutes.dashboard
          : _tabHistory.last;
      _backTarget = target;
      context.go(target);
      return;
    }
    if (_exitTimer?.isActive == true) {
      _exitTimer?.cancel();
      SystemNavigator.pop();
      return;
    }
    _exitTimer = Timer(const Duration(seconds: 2), () => _exitTimer = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.s(context)['pressBackAgainToExit']),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  static const _routes = [
    AppRoutes.aiChat,
    AppRoutes.transactions,
    AppRoutes.dashboard,
    AppRoutes.analytics,
    AppRoutes.settings,
  ];

  void _onTap(int index) {
    final route = _routes[index];
    if (route.isNotEmpty && index != _currentIndex) {
      setState(() => _currentIndex = index);
      context.go(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    _observeTab(location);
    if (location == AppRoutes.dashboard) {
      _currentIndex = 2;
    } else if (location == AppRoutes.transactions) {
      _currentIndex = 1;
    } else if (location == AppRoutes.aiChat) {
      _currentIndex = 0;
    } else if (location == AppRoutes.analytics) {
      _currentIndex = 3;
    } else if (location == AppRoutes.settings) {
      _currentIndex = 4;
    }

    // Detail routes/dialogs pop normally. Root tabs follow visit order back
    // to Home, where two back gestures within two seconds request app exit.
    final canPop = GoRouter.of(context).canPop();

    final l = AppLocalizations.s(context);
    final labels = [
      l['navAI'],
      l['navTransactions'],
      l['navHome'],
      l['navAnalysis'],
      l['navSettings'],
    ];
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !canPop) {
          _back(location);
        }
      },
      child: Scaffold(
        body: widget.child,
        bottomNavigationBar: HideWhenKeyboardVisible(
          child: Container(
            decoration: BoxDecoration(
              color: context.fc.navBackground.withValues(alpha: 0.94),
              border: Border(
                top: BorderSide(color: context.fc.borderLight, width: 1),
              ),
            ),
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Padding(
                  padding: EdgeInsets.only(bottom: bottomPad),
                  child: SizedBox(
                    height: 66 + MediaQuery.textScalerOf(context).scale(11) * 2,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _NavItem(
                          icon: Icons.smart_toy_rounded,
                          label: labels[0],
                          isActive: _currentIndex == 0,
                          onTap: () => _onTap(0),
                        ),
                        _NavItem(
                          icon: Icons.receipt_long_rounded,
                          label: labels[1],
                          isActive: _currentIndex == 1,
                          onTap: () => _onTap(1),
                        ),
                        _HomeButton(
                          label: labels[2],
                          isActive: _currentIndex == 2,
                          onTap: () => _onTap(2),
                        ),
                        _NavItem(
                          icon: Icons.analytics_rounded,
                          label: labels[3],
                          isActive: _currentIndex == 3,
                          onTap: () => _onTap(3),
                        ),
                        _NavItem(
                          icon: Icons.settings_rounded,
                          label: labels[4],
                          isActive: _currentIndex == 4,
                          onTap: () => _onTap(4),
                        ),
                      ].map((item) => Expanded(child: item)).toList(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: FloosyDesign.normal,
              width: 40,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isActive
                    ? FloosyDesign.primaryPurple.withValues(alpha: .15)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: icon == Icons.smart_toy_rounded
                  ? const FloosyAIAvatar(size: 28)
                  : Icon(
                      icon,
                      size: 22,
                      color: isActive
                          ? FloosyDesign.primaryPurple
                          : context.fc.textMuted,
                    ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: isActive ? context.fc.navLabelActive : context.fc.navLabel,
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeButton extends StatelessWidget {
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  const _HomeButton({
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // 50px button + 3px gap + 11px label fits comfortably inside the
            // 72px bar — fixes the "Bottom overflowed by 6px" on all devices.
            AnimatedContainer(
              duration: FloosyDesign.normal,
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: FloosyDesign.purpleGradient,
                borderRadius: BorderRadius.circular(15),
                border: isActive
                    ? null
                    : Border.all(color: context.fc.borderSubtle),
                boxShadow: isActive
                    ? glowShadow(
                        FloosyDesign.primaryPurple,
                        radius: 14,
                        opacity: 0.3,
                      )
                    : null,
              ),
              child: const Icon(
                Icons.home_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: isActive ? context.fc.navLabelActive : context.fc.navLabel,
            ),
          ],
        ),
      ),
    );
  }
}
