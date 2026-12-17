import 'dart:math' as math;
import 'package:flutter/material.dart';

/// يعزل تغيّر الكيبورد داخل الغلاف؛ يعاد استخدام نفس محتوى النموذج دون بنائه مجددًا.
class KeyboardAwarePadding extends StatelessWidget {
  final Widget child;
  final bool constrainHeight;
  const KeyboardAwarePadding({
    super.key,
    required this.child,
    this.constrainHeight = false,
  });

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: inset),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: constrainHeight
          ? ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(
                  0,
                  MediaQuery.sizeOf(context).height - inset,
                ),
              ),
              child: child,
            )
          : child,
    );
  }
}

/// إخفاء التنقل عند الكتابة يؤثر في شريط التنقل وحده، دون اشتراك الصفحة في insets.
class HideWhenKeyboardVisible extends StatelessWidget {
  final Widget child;
  const HideWhenKeyboardVisible({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      MediaQuery.viewInsetsOf(context).bottom > 0
      ? const SizedBox.shrink()
      : child;
}
