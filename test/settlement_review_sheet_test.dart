import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:floosy/core/localization/app_localizations.dart';
import 'package:floosy/domain/entities/transaction_model.dart';
import 'package:floosy/domain/repositories/settlement_review_repository.dart';
import 'package:floosy/features/transactions/presentation/widgets/settlement_review_sheet.dart';
import 'package:floosy/features/transactions/presentation/widgets/transaction_widgets.dart';
import 'package:floosy/theme/app_theme.dart';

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

class _Repository extends Fake implements SettlementReviewRepository {
  int saves = 0;
  bool? same;
  String? selected;
  Completer<void>? gate;
  @override
  Future<void> resolve(
    String userId,
    String transactionId, {
    required bool samePurchase,
    String? purchaseId,
  }) async {
    saves++;
    same = samePurchase;
    selected = purchaseId;
    await gate?.future;
  }
}

Transaction _tx(String id) => Transaction(
  id: id,
  userId: 'u',
  type: TransactionType.purchase,
  source: TransactionSource.sms,
  amountMinor: 6600,
  currency: 'EGP',
  fingerprint: id,
  merchantName: 'TEST RAILWAY محطة القطار',
  cardLast4: '1234',
  status: id == 'debit'
      ? TransactionStatus.pending
      : TransactionStatus.confirmed,
  transactionDate: DateTime(2026, 12, id == 'debit' ? 6 : 2, 14, 31),
);

SettlementReviewDetails _details({bool multiple = false}) {
  final ids = ['purchase', if (multiple) 'second'];
  return SettlementReviewDetails(
    SettlementReview(
      transactionId: 'debit',
      candidateIds: ids,
      decision: SettlementDecision.pending,
    ),
    _tx('debit'),
    ids.map(_tx).toList(),
    {
      'debit':
          'تم خصم 66.00 EGP من ح 0000*****000 فى06/12/2026 09:51:58 AM رصيدك الحالى 5000.00 EGP',
      for (final id in ids)
        id: 'تمت عملية بمبلغ66.00 EGPببطاقة1234** في02/12/26-14:31 عند TEST RAILWAY Downtown EG للإستفسار 19851',
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final language in ['ar', 'en']) {
      final l = AppLocalizations(Locale(language));
      await l.load();
      _locales[language] = l;
    }
  });
  for (final language in ['ar', 'en']) {
    testWidgets(
      '$language compact review keeps both messages, requires choice and prevents double save',
      (tester) async {
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _Repository()..gate = Completer<void>();
        final d = _details(multiple: true);
        final l = _locales[language]!;
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              _Delegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.4)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    constraints: const BoxConstraints(maxHeight: 680),
                    builder: (_) => SettlementReviewSheet(
                      repository: repository,
                      details: d,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text(d.messages['debit']!), findsOneWidget);
        expect(find.text(d.messages['purchase']!), findsNWidgets(2));
        final same = find.widgetWithText(
          FilledButton,
          l['settlementSamePurchase'],
        );
        expect(tester.widget<FilledButton>(same).onPressed, isNull);
        await tester.ensureVisible(
          find.byIcon(Icons.radio_button_unchecked).first,
        );
        await tester.tap(find.byIcon(Icons.radio_button_unchecked).first);
        await tester.pump();
        await tester.ensureVisible(same);
        await tester.tap(same);
        await tester.pump();
        expect(repository.saves, 1);
        expect(repository.same, isTrue);
        expect(repository.selected, 'purchase');
        expect(tester.widget<FilledButton>(same).onPressed, isNull);
        repository.gate!.complete();
        await tester.pumpAndSettle();
        expect(find.byType(SettlementReviewSheet), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$language settlement indicator distinguishes held and resolved money',
      (tester) async {
        final l = _locales[language]!;
        final d = _details();
        await tester.pumpWidget(
          MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              _Delegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: TransactionCard(
                transaction: d.settlement,
                isCredit: false,
                icon: Icons.shopping_bag,
                settlementReview: d.review,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(l['settlementPending']), findsOneWidget);
        expect(find.byIcon(Icons.circle), findsOneWidget);
        expect(find.textContaining('-66'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
