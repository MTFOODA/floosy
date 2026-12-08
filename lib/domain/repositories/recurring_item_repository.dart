import '../entities/recurring_item.dart';

abstract interface class RecurringItemRepository {
  Stream<ItemNotificationAction> get actions;
  ItemNotificationAction? takeLaunchAction();
  Future<String> deviceTimeZone();
  Future<bool> requestPermission();
  Future<List<RecurringItem>> schedules();
  Future<List<ItemOccurrence>> pending();
  Future<List<ItemOccurrence>> history();
  Future<void> save(RecurringItem schedule);
  Future<void> remove(String itemId);
  Future<void> muteToday(String itemId);
  Future<void> synchronize({required bool arabic});
  Future<void> resolve(
    String occurrenceId, {
    bool skip = false,
    int extraMinor = 0,
  });
  Future<void> cancelNotifications();
}
