import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// اسم القناة محفوظ للتوافق؛ المتصفح لا ينشئ منفذًا أو يفتح الخزنة الأصلية.
const notificationChangesPort = 'floosy_notification_changes';

/// يمنع أي إجراء مالي عبر إشعار غير مدعوم؛ لا يوجد مخزن بديل غير مشفّر.
void itemNotificationBackground(NotificationResponse response) {
  throw UnsupportedError(
    'Background financial notification actions require the native Floosy app.',
  );
}
