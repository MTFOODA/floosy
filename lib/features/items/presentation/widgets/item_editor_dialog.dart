import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../core/utils/money_formatter.dart';
import '../../../../core/widgets/common/item_image.dart';
import '../../../../core/widgets/common/item_icon.dart';
import '../../../../domain/entities/image_reference.dart';
import '../../../../domain/entities/item_model.dart';
import '../../../../domain/entities/recurring_item.dart';
import 'item_schedule_form.dart';

class ItemEditorResult {
  final String name;
  final String? nameAr, pickedImagePath;
  final int priceMinor;
  final ItemScheduleDraft schedule;
  const ItemEditorResult({
    required this.name,
    required this.nameAr,
    required this.priceMinor,
    required this.pickedImagePath,
    required this.schedule,
  });
}

/// Owns editing resources until the route finishes its exit transition.
class ItemEditorDialog extends StatefulWidget {
  final Item? existing;
  final RecurringItem? existingSchedule;
  final String? initialCardId;
  final Future<bool> Function()? requestReminderPermission;
  const ItemEditorDialog({
    super.key,
    this.existing,
    this.existingSchedule,
    this.initialCardId,
    this.requestReminderPermission,
  });
  @override
  State<ItemEditorDialog> createState() => _ItemEditorDialogState();
}

class _ItemEditorDialogState extends State<ItemEditorDialog> {
  Item? get existing => widget.existing;
  late final nameController = TextEditingController(text: existing?.name ?? '');
  late final nameArController = TextEditingController(
    text: existing?.nameAr ?? '',
  );
  late final priceController = TextEditingController(
    text: existing == null
        ? ''
        : (existing!.priceMinor / 100).toStringAsFixed(
            existing!.priceMinor % 100 == 0 ? 0 : 2,
          ),
  );
  late String? imageUrl = existing?.imageUrl;
  late final schedule = ItemScheduleDraft(widget.existingSchedule);
  String? validationError;
  bool checking = false;

  @override
  void initState() {
    super.initState();
    schedule.cardId ??= widget.initialCardId;
    if (widget.requestReminderPermission == null) schedule.enabled = false;
  }

  @override
  void dispose() {
    nameController.dispose();
    nameArController.dispose();
    priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return Dialog.fullscreen(
      child: Scaffold(
        backgroundColor: context.fc.background,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(context),
          ),
          title: Text(existing == null ? l['addItem'] : l['editItem']),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ImagePickerTile(
                imageUrl: imageUrl,
                name: nameController.text,
                nameAr: nameArController.text,
                onPicked: (path) {
                  if (mounted) setState(() => imageUrl = path);
                },
              ),
              const SizedBox(height: 18),
              TextField(
                controller: nameController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: l['itemName']),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: nameArController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: l['itemNameAr']),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: priceController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: l['itemPrice']),
              ),
              if (widget.requestReminderPermission != null)
                ItemScheduleForm(draft: schedule),
              if (validationError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    validationError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(20),
          child: SizedBox(
            height: 50,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF147FA9),
                foregroundColor: Colors.white,
              ),
              onPressed: checking
                  ? null
                  : () async {
                      final price = parseMoneyMinor(priceController.text);
                      if (nameController.text.trim().isEmpty ||
                          price == null ||
                          price >= 100000000000000 ||
                          price <= 0 ||
                          !schedule.valid) {
                        setState(
                          () => validationError = l.isArabic
                              ? 'اكتب اسم وسعر صحيح، واختار مصدر الدفع ويوم واحد على الأقل للتكرار.'
                              : 'Enter a name and positive price, and choose a payment source and at least one weekday.',
                        );
                        return;
                      }
                      if (schedule.enabled) {
                        setState(() => checking = true);
                        try {
                          final granted =
                              await widget.requestReminderPermission!();
                          if (!context.mounted ||
                              ModalRoute.of(context)?.isCurrent != true) {
                            return;
                          }
                          if (!granted) {
                            setState(() {
                              checking = false;
                              validationError = l.isArabic
                                  ? 'فعّل إشعارات Floosy من إعدادات الموبايل عشان تحفظ التنبيه.'
                                  : 'Enable Floosy notifications in your phone settings to save reminders.';
                            });
                            return;
                          }
                        } catch (_) {
                          if (context.mounted) {
                            setState(() {
                              checking = false;
                              validationError = l['error'];
                            });
                          }
                          return;
                        }
                      }
                      if (context.mounted) {
                        Navigator.pop(
                          context,
                          ItemEditorResult(
                            name: nameController.text.trim(),
                            nameAr: nameArController.text.trim().isEmpty
                                ? null
                                : nameArController.text.trim(),
                            priceMinor: price,
                            pickedImagePath:
                                imageUrl != null &&
                                    !imageUrl!.startsWith('http')
                                ? imageUrl
                                : null,
                            schedule: schedule,
                          ),
                        );
                      }
                    },
              child: Text(existing == null ? l['add'] : l['save']),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImagePickerTile extends StatelessWidget {
  final String? imageUrl;
  final String name;
  final String? nameAr;
  final ValueChanged<String> onPicked;

  const _ImagePickerTile({
    required this.imageUrl,
    required this.onPicked,
    required this.name,
    this.nameAr,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    return GestureDetector(
      onTap: () async {
        final picker = ImagePicker();
        final picked = await picker.pickImage(
          source: ImageSource.gallery,
          maxWidth: 1024,
          maxHeight: 1024,
          imageQuality: 80,
        );
        if (picked != null && context.mounted) {
          logInfo(
            'ITEM_IMAGE_PICKER picked.path=${picked.path} '
            'isLocal=${isLocalFilePath(picked.path)} '
            'fileExists=${picked.path.startsWith('http') ? 'N/A-URL' : File(picked.path).existsSync()}',
          );
          onPicked(picked.path);
        }
      },
      child: Container(
        width: double.infinity,
        height: 120,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: imageUrl != null && imageUrl!.isNotEmpty
            ? (isLocalFilePath(imageUrl!)
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(imageUrl!),
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: 120,
                      ),
                    )
                  : FloosyItemImage(
                      imageUrl: imageUrl,
                      width: double.infinity,
                      height: 120,
                      radius: 12,
                      fallback: ItemIconPlaceholder(name: name, nameAr: nameAr),
                    ))
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 72,
                    height: 64,
                    child: ItemIconPlaceholder(name: name, nameAr: nameAr),
                  ),
                  const SizedBox(height: 4),
                  Text(l['itemImage'], style: const TextStyle(fontSize: 10)),
                ],
              ),
      ),
    );
  }
}
