import 'package:flutter/material.dart';
import '../../../../core/theme/app_design_system.dart';

class SettingsCard extends StatelessWidget {
  final List<Widget> children;
  const SettingsCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Material(
    color: context.fc.primarySurface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(FloosyDesign.radiusMedium),
      side: BorderSide(color: context.fc.borderSubtle),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i != 0) Divider(height: 1, color: context.fc.borderSubtle),
          children[i],
        ],
      ],
    ),
  );
}

class SettingsTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool alert, enabled;
  const SettingsTile({
    super.key,
    required this.icon,
    required this.label,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.alert = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? onTap : null,
    child: Container(
      constraints: const BoxConstraints(minHeight: 70),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: context.fc.elevatedSurface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child: Badge(
                isLabelVisible: alert,
                backgroundColor: Colors.red,
                child: Icon(icon, size: 21, color: context.fc.textSecondary),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    color: context.fc.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!, style: context.fc.bodyTextSmall),
                ],
              ],
            ),
          ),
          if (trailing != null || onTap != null) const SizedBox(width: 8),
          if (trailing != null)
            trailing!
          else if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              size: 22,
              color: context.fc.textMuted,
            ),
        ],
      ),
    ),
  );
}
