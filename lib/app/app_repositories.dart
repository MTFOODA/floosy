import '../domain/repositories/auth_repository.dart';
import '../domain/repositories/app_preferences_repository.dart';
import '../domain/repositories/money_repository.dart';
import '../domain/repositories/item_repository.dart';
import '../domain/repositories/detected_card_repository.dart';
import '../domain/repositories/profile_repository.dart';
import '../domain/repositories/budget_repository.dart';
import '../domain/repositories/transaction_repository.dart';
import '../domain/repositories/cash_wallet_repository.dart';
import '../domain/repositories/financial_queries_repository.dart';
import '../domain/repositories/sms_repository.dart';
import '../domain/repositories/backup_repository.dart';
import '../domain/repositories/category_repository.dart';
import '../domain/repositories/salary_plan_repository.dart';
import '../domain/repositories/recurring_item_repository.dart';
import '../domain/repositories/settlement_review_repository.dart';
import '../domain/repositories/financial_assistant_repository.dart';
import '../domain/repositories/assistant_image_repository.dart';
import '../domain/repositories/assistant_history_repository.dart';
import '../domain/repositories/credit_repayment_repository.dart';
import '../domain/repositories/investment_repository.dart';

/// Explicit injection seam shared by production and tests.
class AppRepositories {
  final InvestmentRepository? investments;
  final CreditRepaymentRepository? creditRepayments;
  final FinancialAssistantRepository? assistant;
  final AssistantHistoryRepository? assistantHistory;
  final AssistantImageStore? assistantImages;
  final SettlementReviewRepository? settlementReviews;
  final RecurringItemRepository? recurringItems;
  final Future<void> Function(String? userId)? bindNotificationUser;
  final BackupRepository? backup;
  final CategoryRepository? categories;
  final Future<void> Function(String userId)? prepareUser;
  final AccountRepository auth;
  final AppPreferencesRepository preferences;
  final BiometricRepository biometrics;
  final MoneyRepository money;
  final ItemRepository items;
  final DetectedCardRepository cards;
  final UserProfileRepository profile;
  final BudgetRepository budgets;
  final TransactionRepository transactions;
  final CashWalletRepository cash;
  final FinancialQueriesRepository queries;
  final SmsRepository sms;
  final BankMappingsRepository mappings;
  final SalaryPlanRepository salary;
  const AppRepositories({
    this.investments,
    this.creditRepayments,
    this.assistant,
    this.assistantHistory,
    this.assistantImages,
    this.settlementReviews,
    this.recurringItems,
    this.bindNotificationUser,
    this.backup,
    this.categories,
    this.prepareUser,
    required this.auth,
    required this.preferences,
    required this.biometrics,
    required this.money,
    required this.items,
    required this.cards,
    required this.profile,
    required this.budgets,
    required this.transactions,
    required this.cash,
    required this.queries,
    required this.sms,
    required this.mappings,
    required this.salary,
  });
}
