part of 'item_notification_service.dart';

const investmentNotificationCeiling = -1000000000;

mixin InvestmentNotificationAdapter implements InvestmentNotifications {
  FlutterLocalNotificationsPlugin get _plugin;
  bool get _supported;
  Future<void> _initialize();
  Future<T> _serializeNotifications<T>(Future<T> Function() action);
  @override
  Future<bool> requestInvestmentPermission() async {
    await _initialize();
    if (!_supported) return false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          false;
    }
    return await _plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()
            ?.requestPermissions(alert: true, badge: true, sound: true) ??
        false;
  }

  int _investmentId(String id) =>
      investmentNotificationCeiling -
      int.parse(
        sha256.convert(utf8.encode(id)).toString().substring(0, 7),
        radix: 16,
      );
  @override
  Future<InvestmentNoticeResult> reconcileInvestments(
    List<InvestmentNotice> notices, {
    required bool arabic,
  }) => _serializeNotifications(
    () => _reconcileInvestments(notices, arabic: arabic),
  );
  Future<InvestmentNoticeResult> _reconcileInvestments(
    List<InvestmentNotice> notices, {
    required bool arabic,
  }) async {
    await _initialize();
    if (!_supported) return const InvestmentNoticeResult({});
    final pending = await _plugin.pendingNotificationRequests(),
        active = await _plugin.getActiveNotifications();
    final existing = {for (final p in pending) p.id: p.payload};
    final budget = defaultTargetPlatform == TargetPlatform.iOS
        ? (64 -
                  pending
                      .where((p) => p.id > investmentNotificationCeiling)
                      .length)
              .clamp(0, 64)
        : 400;
    var limited = false;
    if (defaultTargetPlatform == TargetPlatform.android) {
      limited =
          await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.areNotificationsEnabled() ==
          false;
    } else {
      limited =
          (await _plugin
                  .resolvePlatformSpecificImplementation<
                    IOSFlutterLocalNotificationsPlugin
                  >()
                  ?.checkPermissions())
              ?.isEnabled ==
          false;
    }
    final permissionLimited = limited;
    final clock = DateTime.now();
    final latest = <String, InvestmentNotice>{};
    for (final notice in notices.where((n) => !n.payment.due.isAfter(clock))) {
      final group = '${notice.payment.planId}:${notice.kind.name}';
      final prior = latest[group];
      if (prior == null || prior.payment.due.isBefore(notice.payment.due)) {
        latest[group] = notice;
      }
    }
    final wanted = [
      ...latest.values,
      ...notices.where((n) => n.payment.due.isAfter(clock)),
    ]..sort((a, b) => a.payment.due.compareTo(b.payment.due));
    final desiredIds = <int>{}, accepted = <String>{}, allocated = <int>{};
    var futureCount = 0;
    for (final notice in wanted) {
      final p = notice.payment;
      final future = p.due.isAfter(clock);
      if (future && futureCount++ >= budget) {
        limited = true;
        continue;
      }
      var id = _investmentId(p.id);
      while (allocated.contains(id)) {
        id++;
      }
      allocated.add(id);
      desiredIds.add(id);
      final title = switch (notice.kind) {
        InvestmentNoticeKind.payout =>
          arabic
              ? 'موعد عائد ${p.displayName(true)}'
              : '${p.displayName(false)} return due',
        InvestmentNoticeKind.maturity =>
          arabic
              ? 'تنبيه استحقاق ${p.displayName(true)}'
              : '${p.displayName(false)} maturity reminder',
        InvestmentNoticeKind.breakAvailable =>
          arabic
              ? 'موعد إتاحة الكسر المسجل: ${p.displayName(true)}'
              : '${p.displayName(false)} recorded early redemption date',
      };
      final target = notice.milestoneDate;
      final body = notice.kind == InvestmentNoticeKind.payout
          ? '${formatMoney(p.amountMinor, symbol: arabic ? 'ج.م.' : 'EGP')} ••••${notice.last4} — ${arabic ? 'افتح لمراجعة الإيداع وتأكيده' : 'Open to review and confirm the deposit'}'
          : '${target!.year}/${target.month}/${target.day} ••••${notice.last4} — ${arabic ? 'حسب المدة المسجلة. افتح لمراجعة التفاصيل' : 'Based on the term you recorded. Open to review details'}';
      final payload = jsonEncode({
        'investment': p.id,
        'signature': sha256
            .convert(utf8.encode('$title|$body|${p.due.toIso8601String()}'))
            .toString(),
      });
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'investment_returns',
          arabic ? 'عوائد الشهادات والودائع' : 'Investment returns',
          icon: 'ic_stat_floosy',
          importance: Importance.high,
          priority: Priority.high,
          visibility: NotificationVisibility.private,
          styleInformation: BigTextStyleInformation(body),
        ),
        iOS: const DarwinNotificationDetails(),
      );
      if (future) {
        if (existing[id] == payload) {
          if (!permissionLimited && !p.notified) accepted.add(p.id);
          continue;
        }
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          tz.TZDateTime.from(p.due, tz.UTC),
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: payload,
        );
        if (!permissionLimited) accepted.add(p.id);
      } else if (!permissionLimited &&
          !p.notified &&
          !active.any((a) => a.id == id)) {
        await _plugin.show(id, title, body, details, payload: payload);
        accepted.add(p.id);
      }
    }
    for (final id in {
      ...pending
          .where((p) => p.id <= investmentNotificationCeiling)
          .map((p) => p.id),
      ...active
          .where((p) => p.id != null && p.id! <= investmentNotificationCeiling)
          .map((p) => p.id!),
    }) {
      if (!desiredIds.contains(id)) await _plugin.cancel(id);
    }
    return InvestmentNoticeResult(accepted, limited: limited);
  }

  @override
  Future<void> cancelInvestmentNotifications() =>
      _serializeNotifications(() async {
        await _initialize();
        if (!_supported) return;
        final pending = await _plugin.pendingNotificationRequests(),
            active = await _plugin.getActiveNotifications();
        for (final id in {
          ...pending
              .where((p) => p.id <= investmentNotificationCeiling)
              .map((p) => p.id),
          ...active
              .where(
                (p) => p.id != null && p.id! <= investmentNotificationCeiling,
              )
              .map((p) => p.id!),
        }) {
          await _plugin.cancel(id);
        }
      });
}
