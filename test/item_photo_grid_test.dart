import 'package:floosy/domain/entities/recurring_item.dart';
import 'support/inert_finance_cubit.dart';
import 'package:floosy/domain/entities/detected_card_model.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/auth_session.dart';
import 'package:floosy/domain/entities/item_model.dart';
import 'package:floosy/domain/repositories/auth_repository.dart';
import 'package:floosy/domain/repositories/item_repository.dart';
import 'package:floosy/domain/repositories/financial_queries_repository.dart';
import 'package:floosy/domain/usecases/load_items.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/items_cubit.dart';
import 'package:floosy/features/items/presentation/cubit/recurring_items_cubit.dart';
import 'package:floosy/features/items/presentation/screens/items_screen.dart';
import 'package:floosy/features/items/presentation/widgets/item_photo_card.dart';
import 'package:floosy/theme/app_theme.dart';
import 'package:floosy/domain/usecases/load_finances.dart';

final _locales = <String, AppLocalizations>{};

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

class _Account implements AccountRepository {
  @override
  AccountSession? get session => const AccountSession(AccountUser(id: 'u'));
  @override
  Stream<AccountUpdate> get changes => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Items implements ItemRepository {
  List<Item> values = [];
  @override
  Future<List<Item>> getAllItems(String userId) async => values;
  @override
  Future<Item> updateItem(Item item) async {
    values = [for (final value in values) value.id == item.id ? item : value];
    return item;
  }

  @override
  Future<void> archiveItem(String itemId) async {
    final item = values.singleWhere((i) => i.id == itemId);
    await updateItem(item.copyWith(isArchived: true, isActive: false));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Queries implements FinancialQueriesRepository {
  @override
  Future<Map<String, int>> getConfirmedItemUsageCounts(
    String userId,
    int year,
    int month,
  ) async => {};
  @override
  Future<bool> isHighFrequency({
    required String userId,
    required String itemId,
  }) async => false;
  @override
  Future<String?> resolveImage(String reference) async => reference;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget child, {String language = 'ar'}) => MaterialApp(
  locale: Locale(language),
  supportedLocales: supportedLocales,
  theme: AppTheme.lightTheme,
  darkTheme: const bool.fromEnvironment('ITEM_PREVIEW')
      ? AppTheme.darkTheme.copyWith(
          textTheme: AppTheme.darkTheme.textTheme.apply(
            fontFamily: 'ItemPreview',
          ),
        )
      : AppTheme.darkTheme,
  themeMode: ThemeMode.dark,
  localizationsDelegates: const [
    _Delegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: child,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fontPath = Platform.environment['ITEM_PREVIEW_FONT'];
    if (const bool.fromEnvironment('ITEM_PREVIEW') && fontPath != null) {
      await (FontLoader('ItemPreview')..addFont(
            Future.value(
              ByteData.sublistView(await File(fontPath).readAsBytes()),
            ),
          ))
          .load();
    }
    for (final code in ['ar', 'en']) {
      final l = AppLocalizations(Locale(code));
      await l.load();
      _locales[code] = l;
    }
  });
  const samples = [
    Item(
      id: 'i1',
      userId: 'u',
      name: 'Daily transport',
      nameAr: 'مواصلات الشغل',
      priceMinor: 2000,
      icon: '🚗',
    ),
    Item(
      id: 'i2',
      userId: 'u',
      name: 'Breakfast',
      nameAr: 'الفطار',
      priceMinor: 2500,
      icon: '☕',
    ),
    Item(
      id: 'i3',
      userId: 'u',
      name: 'Subscription',
      nameAr: 'اشتراك الإنترنت المنزلي',
      priceMinor: 35000,
    ),
    Item(
      id: 'i4',
      userId: 'u',
      name: 'Charity',
      nameAr: 'صدقة',
      priceMinor: 10000,
      isActive: false,
    ),
  ];
  testWidgets(
    'changing selected card immediately changes the item list; legacy items have a separate view',
    (tester) async {
      final auth = AuthCubit(_Account());
      final repository = _Items()..values = samples.take(3).toList();
      final items = ItemsCubit(repository, _Queries(), () => 'u', () {});
      items.clear(ItemsSnapshot(all: repository.values));
      final a = DetectedCard(
        id: 'a',
        userId: 'u',
        last4: '1234',
        bankName: 'CIB',
      );
      final b = DetectedCard(
        id: 'b',
        userId: 'u',
        last4: '1234',
        bankName: 'NBE',
      );
      final finance = inertFinance(card: a);
      final recurring = RecurringItemsCubit(
        null,
        () => 'u',
        () => false,
        () {},
      );
      recurring.applyCommittedSchedule(
        RecurringItem.cardAssignment(samples[0].id, a.id),
      );
      recurring.applyCommittedSchedule(
        RecurringItem.cardAssignment(samples[1].id, b.id),
      );
      addTearDown(auth.close);
      addTearDown(items.close);
      addTearDown(recurring.close);
      addTearDown(finance.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: auth),
            BlocProvider.value(value: items),
            BlocProvider.value(value: finance),
            BlocProvider.value(value: recurring),
          ],
          child: _app(const ItemsScreen(), language: 'en'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(samples[0].name), findsOneWidget);
      expect(find.text(samples[1].name), findsNothing);
      finance.clear(FinanceSnapshot.empty().withCard(b));
      await tester.pumpAndSettle();
      expect(find.text(samples[0].name), findsNothing);
      expect(find.text(samples[1].name), findsOneWidget);
      await tester.tap(find.byTooltip(_locales['en']!['itemsUnassigned']));
      await tester.pumpAndSettle();
      expect(find.text(samples[2].name), findsOneWidget);
      expect(find.text(samples[1].name), findsNothing);
      expect(repository.values, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );
  for (final language in ['ar', 'en']) {
    testWidgets(
      'photo grid uses two columns and separates long press from purchase in $language',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var taps = 0, presses = 0;
        await tester.pumpWidget(
          _app(
            Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ItemPhotoGrid(
                    items: samples,
                    schedules: const [],
                    onTap: (_) => taps++,
                    onLongPress: (_) => presses++,
                  ),
                ),
              ),
            ),
            language: language,
          ),
        );
        await tester.pumpAndSettle();
        final first = find.byKey(const ValueKey('i1'));
        final second = find.byKey(const ValueKey('i2'));
        expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
        expect(find.text('🚗'), findsNothing);
        expect(find.text('☕'), findsNothing);
        await tester.longPress(first);
        expect(presses, 1);
        expect(taps, 0);
        await tester.tap(first);
        expect(taps, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'management grid long press offers suspension and resume without deleting the item',
    (tester) async {
      final repository = _Items()..values = [samples.first];
      final auth = AuthCubit(_Account());
      final items = ItemsCubit(repository, _Queries(), () => 'u', () {});
      items.clear(ItemsSnapshot(all: repository.values));
      final finance = inertFinance(
        card: DetectedCard(id: 'card-a', userId: 'u', last4: '1234'),
      );
      addTearDown(finance.close);
      final recurring = RecurringItemsCubit(
        null,
        () => 'u',
        () => false,
        () {},
      );
      recurring.applyCommittedSchedule(
        RecurringItem(
          itemId: samples.first.id,
          revision: 'r',
          timeZone: 'UTC',
          cardId: 'card-a',
          startDate: DateTime(2026),
          hour: 8,
          minute: 0,
          enabled: false,
        ),
      );
      addTearDown(auth.close);
      addTearDown(items.close);
      addTearDown(recurring.close);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider.value(value: auth),
            BlocProvider.value(value: items),
            BlocProvider.value(value: recurring),
            BlocProvider.value(value: finance),
          ],
          child: _app(const ItemsScreen(), language: 'en'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(ItemPhotoCard));
      await tester.pumpAndSettle();
      expect(find.text(_locales['en']!['edit']), findsOneWidget);
      expect(find.text(_locales['en']!['delete']), findsOneWidget);
      expect(find.text('Mute reminders for today'), findsOneWidget);
      await tester.tap(find.text('Suspend item'));
      await tester.pumpAndSettle();
      expect(repository.values.single.isActive, isFalse);
      expect(repository.values.single.isArchived, isFalse);
      expect(find.text('Suspended'), findsOneWidget);
      await tester.longPress(find.byType(ItemPhotoCard));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume item'));
      await tester.pumpAndSettle();
      expect(repository.values.single.isActive, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'photo card renders a stored image and preview without legacy item symbols',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      const picture =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      await tester.pumpWidget(
        RepositoryProvider<FinancialQueriesRepository>.value(
          value: _Queries(),
          child: _app(
            RepaintBoundary(
              key: key,
              child: Scaffold(
                appBar: AppBar(title: const Text('عناصري')),
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ItemPhotoGrid(
                    items: [
                      samples.first.copyWith(imageUrl: picture),
                      ...samples.skip(1),
                    ],
                    schedules: const [],
                    onTap: (_) {},
                    onLongPress: (_) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('ITEM_PREVIEW')) {
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(
            'output/item-grid-preview.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    },
  );
}
