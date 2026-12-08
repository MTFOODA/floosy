import 'package:flutter/foundation.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/recurring_item.dart';
import 'package:floosy/domain/entities/notification_timeline.dart';
import 'package:floosy/domain/repositories/recurring_item_repository.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:floosy/theme/app_theme.dart';
import 'package:floosy/domain/repositories/financial_queries_repository.dart';
import 'package:floosy/core/widgets/common/item_image.dart';

final _locales = <String, AppLocalizations>{};

class _Images extends Fake implements FinancialQueriesRepository {
  @override
  Future<String?> resolveImage(String reference) async =>
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
}

class _Delegate extends LocalizationsDelegate<AppLocalizations> {
  const _Delegate();
  @override
  bool isSupported(Locale locale) => _locales.containsKey(locale.languageCode);
  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture(_locales[locale.languageCode]!);
  @override
  bool shouldReload(_Delegate old) => false;
}

class _Inbox extends Fake implements RecurringItemRepository {
  List<ItemOccurrence> values;
  bool settingsUnavailable = false;
  Completer<void>? schedulingGate;
  final schedulingStarted = Completer<void>();
  _Inbox(this.values);
  @override
  Stream<ItemNotificationAction> get actions => const Stream.empty();
  @override
  ItemNotificationAction? takeLaunchAction() => null;
  @override
  Future<void> synchronize({required bool arabic}) async {
    if (!schedulingStarted.isCompleted) schedulingStarted.complete();
    await schedulingGate?.future;
  }

  @override
  Future<List<RecurringItem>> schedules() async {
    if (settingsUnavailable) throw StateError('Schedule settings unavailable');
    return [];
  }

  @override
  Future<List<ItemOccurrence>> history() async => values;
  @override
  Future<List<ItemOccurrence>> pending() async =>
      values.where((o) => o.status == 'pending').toList();
  @override
  Future<void> resolve(
    String id, {
    bool skip = false,
    int extraMinor = 0,
  }) async {
    values = [
      for (final o in values)
        o.id != id
            ? o
            : ItemOccurrence.fromJson({
                ...o.toJson(),
                'status': skip ? 'skipped' : 'paid',
                'total_minor': o.amountMinor + extraMinor,
                'extra_minor': extraMinor,
                'resolved_at': DateTime.now().toUtc().toIso8601String(),
              }),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final code in ['ar', 'en']) {
      final l = AppLocalizations(Locale(code));
      await l.load();
      _locales[code] = l;
    }
  });
  test(
    'stored notifications are visible while the native scheduler is still blocked',
    () async {
      final gate = Completer<void>();
      final inbox = _Inbox([
        ItemOccurrence(
          id: 'existing',
          userId: 'u',
          itemId: 'i',
          revision: 'v',
          name: 'Transport',
          currency: 'EGP',
          cardId: 'c',
          due: DateTime(2026),
          amountMinor: 2000,
          notificationId: 1,
          payWithCash: true,
          status: 'skipped',
        ),
      ])..schedulingGate = gate;
      final cubit = RecurringItemsCubit(inbox, () => 'u', () => false, () {});
      final loading = cubit.reload();
      await inbox.schedulingStarted.future;
      expect(cubit.state.history.single.id, 'existing');
      expect(cubit.state.loading, isTrue);
      gate.complete();
      await loading;
      expect(cubit.state.history.single.id, 'existing');
      expect(cubit.state.loading, isFalse);
      await cubit.close();
    },
  );
  test('history and pending badge survive schedule-loading failures', () async {
    final inbox = _Inbox([
      ItemOccurrence(
        id: 'pending',
        userId: 'u',
        itemId: 'i',
        revision: 'v',
        name: 'Transport',
        currency: 'EGP',
        cardId: 'c',
        due: DateTime(2026),
        amountMinor: 2000,
        notificationId: 1,
        payWithCash: true,
      ),
    ])..settingsUnavailable = true;
    final cubit = RecurringItemsCubit(inbox, () => 'u', () => false, () {});
    addTearDown(cubit.close);
    await cubit.reload();
    expect(cubit.state.failed, isTrue);
    expect(cubit.state.history.single.id, 'pending');
    expect(cubit.state.pending.single.id, 'pending');
    await cubit.resolve('pending');
    expect(cubit.state.history.single.id, 'pending');
    expect(cubit.state.history.single.status, 'paid');
    expect(cubit.state.pending, isEmpty);
  });
  for (final language in ['ar', 'en']) {
    testWidgets(
      '$language inbox keeps today open, older periods collapsed and can resolve a reminder',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        ItemOccurrence row(String id, DateTime due) => ItemOccurrence(
          id: id,
          userId: 'u',
          itemId: 'i',
          revision: 'v',
          name: id,
          currency: 'EGP',
          cardId: 'c',
          due: due,
          amountMinor: 2000,
          notificationId: 1,
          payWithCash: true,
          imageUrl: 'vault-media:photo',
        );
        final inbox = _Inbox([
          row('today-reminder', today),
          ItemOccurrence.fromJson({
            ...row('finished-today', today).toJson(),
            'status': 'paid',
            'image_url': null,
          }),
          row('old-reminder', DateTime(now.year, now.month - 1, 2)),
        ]);
        final cubit = RecurringItemsCubit(
          inbox,
          () => 'u',
          () => language == 'ar',
          () {},
        );
        addTearDown(cubit.close);
        await cubit.reload();
        await tester.pumpWidget(
          BlocProvider.value(
            value: cubit,
            child: MaterialApp(
              locale: Locale(language),
              supportedLocales: supportedLocales,
              theme: AppTheme.darkTheme,
              localizationsDelegates: const [
                _Delegate(),
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.4)),
                child: child!,
              ),
              home: RepositoryProvider<FinancialQueriesRepository>.value(
                value: _Images(),
                child: const NotificationsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(language == 'ar' ? 'اليوم' : 'Today'), findsOneWidget);
        expect(find.text('today-reminder'), findsOneWidget);
        expect(find.text('finished-today'), findsOneWidget);
        final originalOrder = groupNotifications(
          cubit.state.history,
          now: now,
        ).first.entries.map((o) => o.id).toList();
        expect(find.byType(FloosyItemImage), findsOneWidget);
        final thumbnail = tester.widget<FloosyItemImage>(
          find.byType(FloosyItemImage),
        );
        expect(thumbnail.width, 64);
        expect(thumbnail.height, 64);
        final photoRect = tester.getRect(find.byType(FloosyItemImage));
        final nameRect = tester.getRect(find.text('today-reminder'));
        expect(photoRect.size, const Size(64, 64));
        if (language == 'ar') {
          expect(nameRect.right, lessThan(photoRect.left));
        } else {
          expect(nameRect.left, greaterThan(photoRect.right));
        }
        expect(find.text('old-reminder'), findsNothing);
        expect(find.text(language == 'ar' ? 'اخصم' : 'Deduct'), findsOneWidget);
        expect(
          find.text(language == 'ar' ? 'أضيف' : 'Add extra'),
          findsOneWidget,
        );
        await tester.tap(find.text(language == 'ar' ? 'الغي' : 'Skip'));
        await tester.pumpAndSettle();
        expect(
          find.text(language == 'ar' ? 'تم تخطّي المرة دي' : 'Skipped'),
          findsOneWidget,
        );
        expect(inbox.values.first.status, 'skipped');
        expect(find.text('today-reminder'), findsOneWidget);
        expect(find.text('finished-today'), findsOneWidget);
        expect(
          groupNotifications(
            cubit.state.history,
            now: now,
          ).first.entries.map((o) => o.id),
          originalOrder,
        );
        expect(
          find.textContaining(
            language == 'ar' ? 'وقت الاختيار:' : 'Action time:',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
