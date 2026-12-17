/// تنفيذ إشعارات الخلفية الأصلي لا يدخل حزمة المتصفح أو يستورد SQLite فيها.
library;

export 'item_notification_background_web.dart'
    if (dart.library.io) 'item_notification_background_native.dart';
