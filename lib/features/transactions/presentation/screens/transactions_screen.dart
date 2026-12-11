import '../../../../app/app_runtime.dart';
import '../../../../domain/entities/item_model.dart' as item_entities;
import '../widgets/transaction_edit_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import '../../../../core/services/sms_permission_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:floosy/features/auth/presentation/cubit/auth_cubit.dart';
import 'package:floosy/features/dashboard/presentation/cubit/finance_cubit.dart';
import 'package:floosy/features/settings/presentation/cubit/cards_cubit.dart';
import 'package:floosy/features/transactions/presentation/cubit/sms_cubit.dart';
import 'package:floosy/features/transactions/presentation/cubit/transaction_commands_cubit.dart';
import 'package:floosy/features/transactions/presentation/state/transactions_list_cubit.dart';
import 'package:floosy/core/state/refresh_cubit.dart';
import 'package:floosy/features/transactions/presentation/state/transaction_display_filter.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/localization/app_localizations.dart';
import '../../../../core/theme/app_design_system.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../../domain/entities/transaction_model.dart';
import '../../../../domain/entities/bank_directory.dart';
import '../../../../core/state/bank_catalog_cubit.dart';
import '../../../../domain/services/card_ownership.dart';
import '../../../../routing/app_routes.dart';
import '../widgets/transaction_filter_sheet.dart';
import '../widgets/transaction_filter_chips.dart';
import '../widgets/transaction_widgets.dart';
import '../widgets/settlement_review_sheet.dart';
import '../../../../domain/repositories/settlement_review_repository.dart';

/// Transactions screen.
///
/// LOADING ARCHITECTURE (the stable version):
///
///   TransactionsScreen
///     â†’ [TransactionsListCubit]  (single owner of list state)
///       â†’ transactionRepository       (LOCAL db is the source of truth)
///         â†’ Drift (NativeDatabase.createInBackground â€” background isolate)
///
///   pull-to-refresh â†’ controller.refresh()
///     â†’ SmsPollingService.scanNow()   (NEW SMS only, single-flight)
///     â†’ local reload                  (never a historical re-scan)
///
///   filter icon â†’ [TransactionDisplayFilter] (DISPLAY ONLY)
///     â†’ controller.load()             (re-query; never an SMS scan)
///
/// The screen renders EXACTLY ONE scrollable ([CustomScrollView]); loading,
/// empty, error and data states are slivers inside it, so there are no nested
/// vertical scrollables and no extent swaps mid-gesture.
class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  TransactionsListCubit? _controller;
  Map<String, String> _bankIdentities = const {};
  Map<String, SettlementReview> _settlementReviews = const {};
  String? _bankIdentityOwner;
  String _searchQuery = '';
  final _searchController = TextEditingController();

  /// Index of the active type-filter chip (0 = All). Purely a display filter
  /// over the loaded list â€” it never touches the DB or the SMS pipeline.
  int _activeFilterIndex = 0;

  TransactionsListCubit _ensureController() {
    final existing = _controller;
    if (existing != null) return existing;
    final auth = context.read<AuthCubit>();
    final transactions = context.read<TransactionCommandsCubit>();
    final sms = context.read<SmsCubit>();
    final reviewRepository = context
        .read<AppRuntime>()
        .repositories
        .settlementReviews;
    final controller = TransactionsListCubit(
      // Local-first: the local store is the source of truth, so a slow or
      // failing network can never blank the screen (requirement: local data
      // always visible).
      loadLocal: (start, end) async {
        final userId = auth.state.userId;
        if (userId == null) return const [];
        final sw = DateTime.now();
        final rows = await transactions.getTransactionsByRange(
          userId: userId,
          startDateTime: start,
          endDateTime: end,
          // No blocking remote fetch on the UI path. Remote rows are merged by
          // the single-flight background sync below.
          syncWithRemote: false,
        );
        final identities = await transactions.bankNamesForTransactions(userId);
        final reviews =
            await reviewRepository?.reviews(userId) ??
            <String, SettlementReview>{};
        if (mounted && auth.state.userId == userId) {
          _bankIdentities = identities;
          _settlementReviews = reviews;
          _bankIdentityOwner = userId;
        }
        logInfo(
          'TRANSACTIONS_QUERY elapsed_ms='
          '${DateTime.now().difference(sw).inMilliseconds} count=${rows.length}',
        );
        return rows;
      },
      runSmsSync: () async {
        final userId = auth.state.userId;
        if (userId == null) return;
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          if (!mounted ||
              !await SmsPermissionService.ensureSmsPermission(context)) {
            return;
          }
        }
        // Continue at most one bounded page of this account's month history.
        final result = await sms.scanNow(fullScan: true);
        logInfo('TRANSACTIONS_REFRESH_SMS_SCAN result=$result');
      },
    );
    _controller = controller;
    return controller;
  }

  @override
  void initState() {
    super.initState();
    _ensureController().load(start: null, end: null);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _controller?.close();
    _controller = null;
    super.dispose();
  }

  /// Re-queries the stored list for the CURRENT display filter.
  ///
  /// Called when the user changes/clears the display filter, when new
  /// SMS-derived transactions were stored (refresh tick) and after returning
  /// from the add-transaction screen. This NEVER triggers an SMS scan.
  void _reloadForCurrentFilter() {
    final filter = context.read<TransactionFilterCubit>().state;
    _ensureController().load(
      start: filter.startDateTime,
      end: filter.endDateTime,
    );
  }

  // â”€â”€ Provider listeners (all lifecycle-safe) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  //
  // BlocListener owns the refresh and display-filter subscriptions for this
  // screen. Re-querying the local list never starts another SMS scan.
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    // Transactions that belong to no card yet. They are shown in the list (so
    // the user can act on them) but excluded from EVERY card's figures, and
    // they carry the red dot until the card association is resolved.
    final unresolved = context.watch<FinanceCubit>().state.map(
      (data) => data.unassigned,
    );
    final unresolvedIds = (unresolved.value ?? const <Transaction>[])
        .map((t) => t.id)
        .toSet();

    // New SMS-derived transactions were stored â†’ re-query the local list.
    // NO SMS scan happens here â€” the poller already finished its scan.

    // The user changed/cleared the DISPLAY filter â†’ re-query ONLY. This must
    // never invoke an SMS scan and never delete/recreate transactions.

    final controller = _ensureController();
    final filter = context.watch<TransactionFilterCubit>().state;

    return MultiBlocListener(
      listeners: [
        BlocListener<RefreshCubit, int>(
          listener: (_, __) => _reloadForCurrentFilter(),
        ),
        BlocListener<TransactionFilterCubit, TransactionDisplayFilter>(
          listener: (_, __) => _reloadForCurrentFilter(),
        ),
      ],
      child: Scaffold(
        backgroundColor: context.fc.background,
        body: SafeArea(
          // Pull-to-refresh: check for NEW SMS â†’ persist â†’ reload the stored
          // list. Single-flight (controller-level) and NEW-messages-only
          // (poller-level), so it can never re-read the historical inbox.
          child: RefreshIndicator(
            onRefresh: () {
              context.read<FinanceCubit>().reload();
              return controller.refresh(
                start: filter.startDateTime,
                end: filter.endDateTime,
              );
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: FloosyDesign.horizontalPadding(
                      context,
                    ).copyWith(top: 16, bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                l['transactions'],
                                style: context.fc.pageTitle,
                              ),
                            ),
                            const SizedBox(width: 12),
                            // DISPLAY FILTER (date/time range) â€” moved out of
                            // Settings. Tapping opens a range selector that
                            // ONLY changes what is visible.
                            GestureDetector(
                              onTap: _openFilterSheet,
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: filter.isActive
                                      ? FloosyDesign.primaryPurple
                                      : context.fc.primarySurface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: filter.isActive
                                        ? FloosyDesign.primaryPurple
                                        : context.fc.borderSubtle,
                                  ),
                                ),
                                child: Icon(
                                  Icons.filter_list_rounded,
                                  size: 20,
                                  color: filter.isActive
                                      ? Colors.white
                                      : context.fc.textSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: () async {
                                logInfo(
                                  'NAV_TARGET_ROUTE '
                                  '${AppRoutes.addTransaction}',
                                );
                                await context.push(AppRoutes.addTransaction);
                                if (mounted) _reloadForCurrentFilter();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  gradient: FloosyDesign.purpleGradient,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.add_rounded,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      l['add'],
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _buildSearchField(l),
                        const SizedBox(height: 16),
                        // Horizontally scrollable, content-width chips: long
                        // labels ("Purchases", "Transfers Out", localized Arabic)
                        // scroll instead of wrapping mid-word.
                        TransactionChipRow(
                          keys: TransactionChipLabels.keys,
                          activeIndex: _activeFilterIndex,
                          labelFor: _chipLabel,
                          onSelect: _onChipSelected,
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
                // List / loading / error / empty states live INSIDE the one
                // scrollable as slivers â€” no nested vertical scrollables.
                _buildTransactionList(
                  context,
                  l,
                  controller,
                  filter,
                  unresolvedIds,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Search field for the transaction list header.
  Widget _buildSearchField(AppLocalizations l) {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: l['searchTransactions'],
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        suffixIcon: _searchQuery.isNotEmpty
            ? GestureDetector(
                onTap: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
                child: const Icon(Icons.clear_rounded, size: 18),
              )
            : null,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FloosyDesign.radiusMedium),
        ),
        filled: true,
        fillColor: context.fc.elevatedSurface.withValues(alpha: 0.6),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
      ),
      onChanged: (v) => setState(() => _searchQuery = v),
    );
  }

  void _onChipSelected(int index) {
    // DISPLAY-ONLY index switch: no data mutation, no SMS re-scan.
    // The filter NEVER touches ingestion - it only hides/shows rows.
    if (!mounted || _activeFilterIndex == index) return;
    setState(() => _activeFilterIndex = index);
    logInfo('TRANSACTIONS_TYPE_FILTER index=$index (display only)');
  }

  /// Chip label for the type filter at [index]. Resolves through the shared
  /// chip-label keys so every label (EN/AR) stays on ONE line in its own
  /// content-width chip.
  String _chipLabel(String key) {
    final l = AppLocalizations.of(context);
    return l[key];
  }

  Future<void> _openTransactionActions(
    Transaction transaction, {
    bool reviewOnly = false,
  }) async {
    final repository = context
        .read<AppRuntime>()
        .repositories
        .settlementReviews;
    if (_bankIdentityOwner == transaction.userId &&
        _settlementReviews.containsKey(transaction.id) &&
        (reviewOnly ||
            _settlementReviews[transaction.id]!.decision !=
                SettlementDecision.independent) &&
        repository != null) {
      try {
        final details = await repository.details(
          transaction.userId,
          transaction.id,
        );
        if (!mounted ||
            context.read<AuthCubit>().state.userId != transaction.userId) {
          return;
        }
        final saved = await showModalBottomSheet<bool>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .92,
          ),
          builder: (_) =>
              SettlementReviewSheet(repository: repository, details: details),
        );
        if (saved == true && mounted) {
          context.read<RefreshCubit>().refresh();
          _reloadForCurrentFilter();
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                AppLocalizations.s(context)['settlementSaveFailed'],
              ),
            ),
          );
        }
      }
      return;
    }
    final l = AppLocalizations.s(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: context.fc.elevatedSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: sheetContext.fc.borderSubtle,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 18),
              ListTile(
                leading: const Icon(Icons.receipt_long_rounded),
                title: Text(
                  transaction.displayDescription(arabic: l.isArabic) ??
                      l['transactionDetails'],
                ),
                subtitle: Text(
                  '${transaction.amountMinor / 100} ${l.currencySymbol(transaction.currency)}',
                ),
              ),
              const Divider(height: 1),
              if (_settlementReviews.containsKey(transaction.id))
                ListTile(
                  leading: const Icon(Icons.compare_arrows),
                  title: Text(l['settlementReview']),
                  onTap: () => Navigator.pop(sheetContext, 'review'),
                ),
              ListTile(
                leading: const Icon(Icons.rule_folder_outlined),
                title: Text(l['completeTransaction']),
                onTap: () => Navigator.pop(sheetContext, 'complete'),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: Text(
                  l['delete'],
                  style: const TextStyle(color: Colors.red),
                ),
                onTap: () => Navigator.pop(sheetContext, 'delete'),
              ),
              ListTile(
                leading: const Icon(Icons.close),
                title: Text(l['cancel']),
                onTap: () => Navigator.pop(sheetContext),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'review') {
      await _openTransactionActions(transaction, reviewOnly: true);
    } else if (action == 'edit' || action == 'complete') {
      await _showTransactionEditor(transaction);
    } else if (action == 'delete') {
      await _confirmAndDeleteTransaction(transaction);
    }
  }

  Future<void> _showTransactionEditor(Transaction transaction) async {
    final controller = context.read<TransactionCommandsCubit>();
    final categoriesRepository = context
        .read<AppRuntime>()
        .repositories
        .categories;
    try {
      final policy = await controller.editPolicy(transaction);
      final List<item_entities.Category> categories =
          await categoriesRepository?.getUserCategories(transaction.userId) ??
          const [];
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TransactionEditDialog(
          policy: policy,
          categories: categories,
          onSave: (draft) async {
            await controller.saveEdit(draft);
          },
        ),
      );
      if (saved == true && mounted) _reloadForCurrentFilter();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppLocalizations.s(context)['errorLoading'])),
        );
      }
    }
  }

  Future<void> _confirmAndDeleteTransaction(Transaction transaction) async {
    final l = AppLocalizations.s(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l['deleteTransactionTitle']),
        content: Text(l['deleteTransactionBody']),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l['cancel']),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l['delete']),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final userId = context.read<AuthCubit>().state.userId;
    if (userId == null) return;
    await context.read<TransactionCommandsCubit>().deleteTransaction(
      transactionId: transaction.id,
    );
    if (!mounted) return;
    context.read<FinanceCubit>().reload();
    context.read<CardsCubit>().reload();
    context.read<RefreshCubit>().refresh();
    _reloadForCurrentFilter();
  }

  void _openFilterSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.fc.elevatedSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const TransactionFilterSheet(),
    );
  }

  bool _isCreditFn(TransactionType type) =>
      type == TransactionType.income ||
      type == TransactionType.transfer_in ||
      type == TransactionType.refund ||
      type == TransactionType.reversal;

  IconData _typeIconFn(TransactionType type) {
    switch (type) {
      case TransactionType.purchase:
        return Icons.shopping_cart_outlined;
      case TransactionType.atm_withdrawal:
        return Icons.local_atm_outlined;
      case TransactionType.cash_expense:
        return Icons.payments_outlined;
      case TransactionType.income:
        return Icons.trending_up_rounded;
      case TransactionType.transfer_in:
        return Icons.south_west_rounded;
      case TransactionType.transfer_out:
        return Icons.north_east_rounded;
      case TransactionType.refund:
      case TransactionType.reversal:
        return Icons.undo_rounded;
      case TransactionType.adjustment:
        return Icons.tune_rounded;
    }
  }

  List<Transaction> _filterTransactions(List<Transaction> txs) {
    var result = txs;
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      result = result
          .where(
            (t) =>
                (t.merchantName?.toLowerCase().contains(q) ?? false) ||
                (t.notes?.toLowerCase().contains(q) ?? false) ||
                (t.notesAr?.toLowerCase().contains(q) ?? false),
          )
          .toList();
    }
    if (_activeFilterIndex > 0) {
      result = result.where((t) {
        switch (_activeFilterIndex) {
          case 1: // Online / purchases
            return t.type == TransactionType.purchase;
          case 2: // Received Transfer
            return t.type == TransactionType.transfer_in;
          case 3: // Outgoing Transfer (never merged with incoming)
            return t.type == TransactionType.transfer_out;
          case 4: // ATM
            return t.type == TransactionType.atm_withdrawal;
          case 5: // Income
            return t.type == TransactionType.income;
          default:
            return true;
        }
      }).toList();
    }
    return result;
  }

  /// The transaction list as slivers of the SINGLE CustomScrollView.
  ///
  /// RenderError fix: the widget NO LONGER swaps a `Future<List>` inside a
  /// FutureBuilder. The controller owns the state and emits coherent
  /// snapshots (data + loading + errors), so the tree only ever changes
  /// BETWEEN frames with a consistent scroll extent.
  Widget _buildTransactionList(
    BuildContext context,
    AppLocalizations l,
    TransactionsListCubit controller,
    TransactionDisplayFilter filter,
    Set<String> unresolvedCardIds,
  ) {
    final cards = context.watch<CardsCubit>().state.value ?? const [];
    final banks = context.watch<BankCatalogCubit>().state.value ?? const [];
    String? bankNameOf(Transaction transaction) {
      if (_bankIdentityOwner == transaction.userId) {
        final identity = _bankIdentities[transaction.id];
        if (identity != null) return identity;
      }
      for (final bank in banks) {
        if (bank.id == transaction.bankId) return bank.name;
      }
      final cardId = CardOwnership.ownerCardId(transaction, cards);
      for (final card in cards) {
        if (card.id == cardId) return card.bankName;
      }
      return BankCatalog.byIdentity(transaction.merchantName)?.name;
    }

    return BlocBuilder<TransactionsListCubit, TransactionsListState>(
      bloc: controller,
      builder: (context, _) {
        // 1. Hard load failure with nothing to show â†’ actionable error state.
        if (controller.loadError != null &&
            controller.transactions.isEmpty &&
            !controller.loading) {
          return _buildErrorSliver(l);
        }
        // 2. First load â†’ spinner (inside the scrollable, not a nested one).
        if (controller.loading && controller.transactions.isEmpty) {
          return const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final all = controller.transactions;
        final filtered = _filterTransactions(all);

        // 3. Inline banners (never replace the list).
        final banners = <Widget>[];
        if (controller.refreshError != null) {
          banners.add(
            _buildInlineBanner(l['errorLoading'], FloosyDesign.negative),
          );
        }
        if (filter.isActive) {
          banners.add(
            _buildInlineBanner(
              l['filterActiveHint'],
              FloosyDesign.primaryPurple,
            ),
          );
        }

        if (filtered.isEmpty) {
          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: Column(children: banners)),
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 48,
                        color: context.fc.textMuted,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        l['noTransactionsFound'],
                        style: TextStyle(color: context.fc.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        }

        // 4. Group AFTER filtering, once per emitted snapshot.
        final grouped = groupTransactionsByDay(filtered);
        final sortedKeys = grouped.keys.toList();
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(child: Column(children: banners)),
            SliverPadding(
              padding: FloosyDesign.horizontalPadding(context),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate((_, i) {
                  final key = sortedKeys[i];
                  final txs = grouped[key]!;
                  final parts = key.split('-');
                  final dateStr = '${parts[2]}/${parts[1]}/${parts[0]}';
                  return TransactionGroup(
                    dateStr: dateStr,
                    transactions: txs,
                    bankNameOf: bankNameOf,
                    isCredit: _isCreditFn,
                    typeIcon: _typeIconFn,
                    unresolvedCardIds: unresolvedCardIds,
                    settlementReviews:
                        _bankIdentityOwner ==
                            context.read<AuthCubit>().state.userId
                        ? _settlementReviews
                        : const {},
                    onTransactionTap: _openTransactionActions,
                  );
                }, childCount: sortedKeys.length),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildInlineBanner(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(text, style: TextStyle(fontSize: 12, color: color)),
      ),
    );
  }

  Widget _buildErrorSliver(AppLocalizations l) {
    return SliverFillRemaining(
      hasScrollBody: false,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 48,
              color: FloosyDesign.negative,
            ),
            const SizedBox(height: 12),
            Text(
              l['errorLoading'],
              textAlign: TextAlign.center,
              style: TextStyle(color: context.fc.textSecondary),
            ),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: () {
                logInfo('TRANSACTIONS_RETRY_REQUESTED');
                _reloadForCurrentFilter();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 26,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: FloosyDesign.primaryPurple,
                  borderRadius: BorderRadius.circular(FloosyDesign.radiusPill),
                ),
                child: Text(
                  l['retry'],
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
