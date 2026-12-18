import '../data/services/fresh_start_service.dart';
import '../data/services/egypt_work_calendar_service.dart';
import '../data/repositories/credit_repayment_repository.dart';
import '../data/repositories/investment_repository.dart';
import 'package:http/http.dart' as http;
import '../config/supabase_config.dart';
import '../data/repositories/financial_assistant_repository.dart';
import '../data/repositories/assistant_history_repository.dart';
import '../data/services/assistant_image_store.dart';
import '../data/services/notification_session_store.dart';
import '../data/repositories/recurring_item_repository.dart';
import '../core/services/item_notification_service.dart';
import '../data/local/datasources/local_core_adapters.dart';
import '../data/local/datasources/local_auxiliary_adapters.dart';
import '../data/local/datasources/local_sms_adapter.dart';
import '../data/local/datasources/private_record_store.dart';
import '../data/services/private_item_image_service.dart';
import '../data/services/private_sender_mapping_store.dart';
import '../data/services/private_sms_sync_state_store.dart';
import '../data/services/transaction_movement_reconciler.dart';
import 'package:flutter/foundation.dart';
import '../core/services/ios_bank_message_bridge.dart';
import '../data/services/ios_bank_message_repository.dart';
import '../domain/repositories/sms_repository.dart';
import 'app_repositories.dart';
import '../data/services/sms_settlement_review_service.dart';
import '../data/services/egp_exchange_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/local/database/app_database.dart' as db;
import '../data/remote/datasources/auth_remote_datasource.dart';
import '../data/remote/datasources/transaction_remote_datasource.dart';
import '../data/remote/datasources/item_remote_datasource.dart';
import '../data/remote/datasources/category_remote_datasource.dart';
import '../data/remote/datasources/cash_wallet_remote_datasource.dart';
import '../data/remote/datasources/expense_remote_datasource.dart';
import '../data/remote/datasources/budget_remote_datasource.dart';
import '../data/remote/datasources/recurring_expense_remote_datasource.dart';
import '../data/remote/datasources/analytics_remote_datasource.dart';
import '../data/remote/datasources/bank_remote_datasource.dart';
import '../data/remote/datasources/ai_remote_datasource.dart';
import '../data/remote/datasources/money_remote_datasource.dart';
import '../data/remote/datasources/profile_remote_datasource.dart';
import '../data/remote/datasources/sms_remote_datasource.dart';
import '../data/local/datasources/transaction_local_datasource.dart';
import '../data/local/datasources/money_local_datasource.dart';
import '../data/local/datasources/item_local_datasource.dart';
import '../data/local/datasources/expense_local_datasource.dart';
import '../data/local/datasources/detected_card_local_datasource.dart';
import '../data/local/datasources/processed_sms_local_datasource.dart';
import '../data/local/datasources/sms_message_local_datasource.dart';
import '../data/repositories/auth_repository.dart';
import '../data/repositories/transaction_repository.dart';
import '../data/repositories/item_repository.dart';
import '../data/repositories/expense_repository.dart';
import '../data/repositories/category_repository.dart';
import '../data/repositories/cash_wallet_repository.dart';
import '../data/repositories/budget_repository.dart';
import '../data/repositories/recurring_expense_repository.dart';
import '../data/repositories/analytics_repository.dart';
import '../data/repositories/ai_repository.dart';
import '../data/repositories/money_repository.dart';
import '../data/repositories/profile_repository.dart';
import '../data/repositories/detected_card_repository.dart';
import '../data/services/sms_transaction_processor.dart';
import '../data/services/sms_ingestion_service.dart';
import '../data/services/sms_polling_service.dart';
import '../data/services/sms_sync_state_store.dart';
import '../data/services/sms_classification_repair.dart';
import '../data/services/encrypted_backup_service.dart';
import '../data/services/transaction_data_reset_service.dart';
import '../data/services/bank_sender_mapping_store.dart';
import '../core/services/sms_inbox_service.dart';
import '../data/services/high_frequency_service.dart';
import '../data/services/item_image_service.dart';
import '../domain/entities/user_model.dart';
import '../data/repositories/account_repository.dart';
import '../data/repositories/financial_queries_repository.dart';
import '../data/repositories/app_preferences_repository.dart';
import '../data/repositories/salary_plan_repository.dart';
import '../core/services/biometric_lock_service.dart';

/// The only place that constructs infrastructure and concrete repositories.
/// Presentation receives domain ports through its feature Cubits.
class AppDependencies {
  final _assistantHttp = http.Client();
  late final financialAssistant = HostedFinancialAssistant(
    client: _assistantHttp,
    endpoint: Uri.parse(
      '${SupabaseConfig.url}/functions/v1/financial-assistant',
    ),
    publishableKey: SupabaseConfig.publishableKey,
    accessToken: () => supabaseClient.auth.currentSession?.accessToken,
  );
  String? Function() currentUserId = () => null;
  void Function() onDataChanged = () {};
  AppDependencies({
    SupabaseClient? client,
    db.AppDatabase? database,
    TransactionRemoteDataSource? transactionRemote,
    MoneyRemoteDataSource? moneyRemote,
    SmsRemoteDataSource? smsRemote,
    DetectedCardRepository? cards,
    TransactionRepository? transactions,
    SmsInboxService? inbox,
  }) : supabaseClient = client ?? Supabase.instance.client,
       appDatabase = database ?? db.AppDatabase() {
    currentUserId = () => supabaseClient.auth.currentUser?.id;
    transactionRemoteDataSource =
        transactionRemote ??
        LocalTransactionAdapter(
          supabaseClient,
          appDatabase,
          () => currentUserId(),
        );
    moneyRemoteDataSource =
        moneyRemote ??
        LocalMoneyAdapter(supabaseClient, appDatabase, privateRecords);
    smsRemoteDataSource =
        smsRemote ?? LocalSmsAdapter(supabaseClient, privateRecords);
    detectedCardRepository =
        cards ??
        DetectedCardRepository(
          local: detectedCardLocalDataSource,
          remote: null,
        );
    _transactionOverride = transactions;
    _inboxOverride = inbox;
  }
  SmsInboxService? _inboxOverride;
  TransactionRepository? _transactionOverride;
  late final accountRepository = SupabaseAccountRepository(authRepository);
  late final preferences = PrivateAppPreferences(privateRecords);
  late final itemNotifications = ItemNotificationService(
    resolveImage: itemImageService.resolveImage,
  );
  late final creditRepayments = LocalCreditRepaymentRepository(
    findTransaction: transactionLocalDataSource.getTransactionById,
    store: privateRecords,
    transactions: transactionRepository,
    cards: detectedCardRepository,
    money: moneyRepository,
    notifications: itemNotifications,
  );
  late final recurringItems = LocalRecurringItemRepository(
    store: privateRecords,
    items: itemRepository,
    cards: detectedCardRepository,
    money: moneyRepository,
    expenses: expenseLocalDataSource,
    moneyLocal: moneyLocalDataSource,
    notifications: itemNotifications,
    authorizeAction: notificationSession.authorize,
  );
  late final investments = LocalInvestmentRepository(
    store: privateRecords,
    cards: detectedCardRepository,
    transactions: transactionRepository,
    money: moneyRepository,
    notifications: itemNotifications,
    findTransaction: transactionLocalDataSource.getTransactionById,
  );
  late final notificationSession = NotificationSessionStore(appDatabase);
  late final biometrics = BiometricLockService();
  late final queries = FinancialQueries(
    banks: bankRemoteDataSource,
    money: moneyLocalDataSource,
    transactions: transactionRepository,
    frequency: highFrequencyService,
    images: itemImageService,
  );
  final db.AppDatabase appDatabase;
  late final privateRecords = PrivateRecordStore(
    appDatabase,
    () => currentUserId(),
  );
  late final freshStart = FreshStartService(privateRecords);
  late final settlementReviews = SmsSettlementReviewService(
    privateRecords,
    transactionRepository,
    transactionLocalDataSource,
    smsMessageLocalDataSource,
  );
  late final backup = EncryptedBackupService(
    privateRecords,
    afterRestore: (user) async {
      await privateRecords.delete(
        'preferences',
        SmsClassificationRepair.version,
      );
      await SmsClassificationRepair(
        privateRecords,
        smsMessageLocalDataSource,
        transactionRepository,
      ).run(user);
      await settlementReviews.repair(user);
    },
  );
  String? _preparedUser;
  Future<void> prepareUser(String user) async {
    _preparedUser = null;
    if (currentUserId() != user) throw StateError('Account changed');
    await appDatabase.customSelect('SELECT 1').get();
    await freshStart.initialize(user);
    await SmsClassificationRepair(
      privateRecords,
      smsMessageLocalDataSource,
      transactionRepository,
    ).run(user);
    await settlementReviews.repair(user);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await const IosBankMessageBridge().resetTestData(FreshStartService.epoch);
    }
    await detectedCardLocalDataSource.getCards(user);
    await bankSenderMappingStore.getUnknownSenders(user);
    await smsSyncStateStore.read(user);
    if (currentUserId() != user) throw StateError('Account changed');
    _preparedUser = user;
  }

  final SupabaseClient supabaseClient;

  late final AuthRemoteDataSource authRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return AuthRemoteDataSource(supabaseClient);
  })();

  late final TransactionRemoteDataSource transactionRemoteDataSource;

  late final ItemRemoteDataSource itemRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalItemAdapter(
      supabaseClient,
      itemLocalDataSource,
      privateRecords,
    );
  })();

  late final CategoryRemoteDataSource categoryRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalCategoryAdapter(supabaseClient, privateRecords);
  })();

  late final CashWalletRemoteDataSource cashWalletRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalCashAdapter(
      supabaseClient,
      moneyLocalDataSource,
      privateRecords,
    );
  })();

  late final ExpenseRemoteDataSource expenseRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalExpenseAdapter(supabaseClient, appDatabase, privateRecords);
  })();

  late final BudgetRemoteDataSource budgetRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalBudgetAdapter(supabaseClient, privateRecords);
  })();

  late final RecurringExpenseRemoteDataSource recurringExpenseRemoteDataSource =
      (() {
        final supabaseClient = this.supabaseClient;
        return LocalRecurringAdapter(supabaseClient, privateRecords);
      })();

  late final AnalyticsRemoteDataSource analyticsRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalAnalyticsAdapter(supabaseClient, privateRecords);
  })();

  late final AIRemoteDataSource aiRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return LocalAiAdapter(supabaseClient, privateRecords);
  })();

  late final BankRemoteDataSource bankRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return BankRemoteDataSource(supabaseClient);
  })();

  late final TransactionLocalDataSource transactionLocalDataSource = (() {
    final database = appDatabase;
    return TransactionLocalDataSource(database);
  })();

  late final MoneyLocalDataSource moneyLocalDataSource = (() {
    final database = appDatabase;
    return MoneyLocalDataSource(database);
  })();

  late final ItemLocalDataSource itemLocalDataSource = (() {
    final database = appDatabase;
    return ItemLocalDataSource(database);
  })();

  late final ExpenseLocalDataSource expenseLocalDataSource = (() {
    final database = appDatabase;
    return ExpenseLocalDataSource(database);
  })();

  late final MoneyRemoteDataSource moneyRemoteDataSource;

  late final AuthRepository authRepository = (() {
    final authDataSource = authRemoteDataSource;
    return AuthRepository(authDataSource);
  })();

  late final transactionMovementReconciler = TransactionMovementReconciler(
    moneyLocalDataSource,
  );

  late final TransactionRepository transactionRepository =
      _transactionOverride ??
      (() {
        final remoteDataSource = transactionRemoteDataSource;
        final localDataSource = transactionLocalDataSource;
        final moneyLocal = moneyLocalDataSource;
        return TransactionRepository(
          remoteDataSource,
          localDataSource,
          activeUser: () => currentUserId(),
          moneyRemoteDataSource: moneyRemoteDataSource,
          smsRemoteDataSource: null,
          deleteTransactionMovements: moneyLocal.deleteMovementsForTransaction,
          detachSmsTransaction: smsMessageLocalDataSource.detachTransaction,
          reconcileTransactionMovements:
              transactionMovementReconciler.reconcile,
        );
      })();

  late final itemRepository = ItemRepository(
    remoteDataSource: itemRemoteDataSource,
    localDataSource: itemLocalDataSource,
  );
  late final expenseRepository = ExpenseRepository(
    remoteDataSource: expenseRemoteDataSource,
    localDataSource: expenseLocalDataSource,
  );
  late final categoryRepository = CategoryRepository(
    remoteDataSource: categoryRemoteDataSource,
  );
  late final cashWalletRepository = CashWalletRepository(
    remoteDataSource: cashWalletRemoteDataSource,
  );
  late final budgetRepository = BudgetRepository(
    remoteDataSource: budgetRemoteDataSource,
  );
  late final recurringExpenseRepository = RecurringExpenseRepository(
    remoteDataSource: recurringExpenseRemoteDataSource,
  );
  late final analyticsRepository = AnalyticsRepository(
    remoteDataSource: analyticsRemoteDataSource,
  );
  late final aiRepository = AIRepository(remoteDataSource: aiRemoteDataSource);
  late final egyptWorkCalendar = EgyptWorkCalendarService(
    _assistantHttp,
    onChanged: () => onDataChanged(),
  );
  late final salaryRepository = LocalSalaryPlanRepository(
    privateRecords,
    transactionRepository,
    smsMessageLocalDataSource,
    moneyLocalDataSource,
    calendar: egyptWorkCalendar.latest,
  );
  late final MoneyRepository moneyRepository = MoneyRepository(
    remote: moneyRemoteDataSource,
    local: moneyLocalDataSource,
    transactionRepository: transactionRepository,
    cashWalletRepository: cashWalletRepository,
    expenseRepository: expenseRepository,
    detectedCardRepository: detectedCardRepository,
    smsMessageLocalDataSource: smsMessageLocalDataSource,
  );

  late final DetectedCardLocalDataSource detectedCardLocalDataSource = (() {
    return DetectedCardLocalDataSource(records: privateRecords);
  })();

  late final DetectedCardRepository detectedCardRepository;

  late final SMSTransactionProcessor smsTransactionProcessor = (() {
    final moneyRepo = moneyRepository;
    final detectedCardRepo = detectedCardRepository;
    return SMSTransactionProcessor(
      investments: investments,
      creditRepayments: creditRepayments,
      settlementReviews: settlementReviews,
      exchangeService: EgpExchangeService(),
      moneyRepository: moneyRepo,
      detectedCardRepository: detectedCardRepo,
      smsRemoteDataSource: null,
      bankSenderMappingStore: bankSenderMappingStore,
      // ROOT-CAUSE FIX (repeated SMS re-processing): the local processed-SMS
      // ledger MUST be injected. Without it `markProcessed` was never called in
      // production, so `knownHashesLocal` always returned an empty set and every
      // single scan re-parsed every inbox message it saw — the 5-second poller
      // therefore re-processed the same SMS over and over, hammering the platform
      // channel, the parser and the network (the MIUI ANR). The ledger is the
      // authoritative per-message "already processed" identity.
      processedSmsLocalDataSource: processedSmsLocalDataSource,
      smsMessageLocalDataSource: smsMessageLocalDataSource,
    );
  })();

  late final SmsRemoteDataSource smsRemoteDataSource;

  late final BankSenderMappingStore bankSenderMappingStore = (() {
    return PrivateSenderMappingStore(privateRecords);
  })();

  late final SmsInboxService smsInboxService = (() {
    return _inboxOverride ?? SmsInboxService();
  })();

  late final SmsSyncStateStore smsSyncStateStore = (() {
    return PrivateSmsSyncStateStore(privateRecords);
  })();

  late final SmsMessageLocalDataSource smsMessageLocalDataSource = (() {
    return SmsMessageLocalDataSource(appDatabase);
  })();

  late final ProcessedSmsLocalDataSource processedSmsLocalDataSource = (() {
    return ProcessedSmsLocalDataSource(appDatabase);
  })();

  late final SmsIngestionService smsIngestionService = (() {
    return SmsIngestionService(
      inboxService: smsInboxService,
      processor: smsTransactionProcessor,
      smsRemoteDataSource: null,
      processedSmsLocalDataSource: processedSmsLocalDataSource,
    );
  })();

  late final SmsPollingService smsPollingService = (() {
    final service = SmsPollingService(
      ingestion: smsIngestionService,
      resolveUserId: () async =>
          _preparedUser == currentUserId() ? currentUserId() : null,
      resolveKnownBanks: () async {
        try {
          return await queries.getBanks();
        } catch (_) {
          // Catalog unavailable - the parser still detects banks statically.
          return const <Bank>[];
        }
      },
      syncStateStore: smsSyncStateStore,
      processedSmsLocalDataSource: processedSmsLocalDataSource,
      onTransactionsCreated: (count) {
        // Refresh financial state everywhere (Home summary, per-card summary,
        // detected cards, transaction lists) without blocking or rebuilding
        // the poller.
        onDataChanged();
      },
    );
    return service;
  })();

  late final SmsRepository smsRepository = _createSmsRepository();
  SmsRepository _createSmsRepository() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return smsPollingService;
    }
    return IosBankMessageRepository(
      bridge: const IosBankMessageBridge(),
      isProcessed: processedSmsLocalDataSource.isProcessed,
      process: (userId, message) async {
        List<Bank> banks;
        try {
          banks = await queries.getBanks().timeout(const Duration(seconds: 8));
        } catch (_) {
          banks = const [];
        }
        return smsTransactionProcessor.process(
          userId: userId,
          sender: message.sender,
          smsContent: message.body,
          receivedAt: message.receivedAt,
          knownBanks: banks,
        );
      },
      onChanged: () => onDataChanged(),
    );
  }

  late final TransactionDataResetService transactionDataResetService = (() {
    return TransactionDataResetService(
      transactionLocal: transactionLocalDataSource,
      transactionRemote: transactionRemoteDataSource,
      expenseLocal: expenseLocalDataSource,
      moneyLocal: moneyLocalDataSource,
      smsRemote: smsRemoteDataSource,
      detectedCardLocal: detectedCardLocalDataSource,
      processedSmsLocal: processedSmsLocalDataSource,
      syncStateStore: smsSyncStateStore,
    );
  })();

  late final HighFrequencyService highFrequencyService = (() {
    final local = moneyLocalDataSource;
    return HighFrequencyService(local);
  })();

  late final ItemImageService itemImageService = (() {
    return PrivateItemImageService(supabaseClient, privateRecords);
  })();

  late final ProfileRemoteDataSource profileRemoteDataSource = (() {
    final supabaseClient = this.supabaseClient;
    return ProfileRemoteDataSource(supabaseClient);
  })();

  late final UserProfileRepository profileRepository = (() {
    final remote = profileRemoteDataSource;
    return UserProfileRepository(remoteDataSource: remote);
  })();
  AppRepositories repositories() => AppRepositories(
    investments: investments,
    creditRepayments: creditRepayments,
    assistantHistory: LocalAssistantHistoryRepository(privateRecords),
    assistant: financialAssistant,
    assistantImages: LocalAssistantImageStore(privateRecords, itemRepository),
    settlementReviews: settlementReviews,
    recurringItems: recurringItems,
    bindNotificationUser: notificationSession.bind,
    backup: backup,
    categories: categoryRepository,
    auth: accountRepository,
    preferences: preferences,
    biometrics: biometrics,
    money: moneyRepository,
    items: itemRepository,
    cards: detectedCardRepository,
    profile: profileRepository,
    budgets: budgetRepository,
    transactions: transactionRepository,
    cash: cashWalletRepository,
    queries: queries,
    sms: smsRepository,
    mappings: bankSenderMappingStore,
    salary: salaryRepository,
    prepareUser: prepareUser,
  );
  Future<void> close() async {
    _assistantHttp.close();
    smsRepository.stop();
    await appDatabase.close();
  }
}
