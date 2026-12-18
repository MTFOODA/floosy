import 'package:flutter/material.dart';
import '../../localization/app_localizations.dart';
import '../../theme/app_design_system.dart';

/// Shared spacing and alignment for populated sections on Home.
class HomeSection extends StatelessWidget {
  final String title;
  final VoidCallback onSeeAll;
  final Widget child;

  const HomeSection({
    super.key,
    required this.title,
    required this.onSeeAll,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: context.fc.sectionTitle)),
            const SizedBox(width: 12),
            TextButton(
              onPressed: onSeeAll,
              style: TextButton.styleFrom(
                foregroundColor: FloosyDesign.brightPurple,
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
                padding: EdgeInsets.zero,
                minimumSize: const Size(64, 48),
                alignment: AlignmentDirectional.centerEnd,
              ),
              child: Text(AppLocalizations.s(context)['seeAll']),
            ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}
