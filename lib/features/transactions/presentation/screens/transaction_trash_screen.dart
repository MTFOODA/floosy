import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../../../../core/localization/app_localizations.dart';
import '../../../../domain/entities/trashed_transaction.dart';
import '../../../../domain/entities/transaction_model.dart';
import '../../../auth/presentation/cubit/auth_cubit.dart';
import '../../../settings/presentation/cubit/cards_cubit.dart';
import '../cubit/transaction_commands_cubit.dart';
import '../widgets/transaction_widgets.dart';

class TransactionTrashScreen extends StatefulWidget {
  const TransactionTrashScreen({super.key});
  @override
  State<TransactionTrashScreen> createState() => _TransactionTrashScreenState();
}

class _TransactionTrashScreenState extends State<TransactionTrashScreen> {
  List<TrashedTransaction> _rows = const [];
  Map<String, String> _banks = const {};
  String? _owner;
  bool _loading = true, _failed = false, _working = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final user = context.read<AuthCubit>().state.userId;
    final request = ++_request;
    setState(() {
      if (_owner != user) {
        _rows = const [];
        _banks = const {};
      }
      _owner = user;
      _loading = true;
      _failed = false;
    });
    if (user == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final commands = context.read<TransactionCommandsCubit>();
      final rows = await commands.getTrashedTransactions();
      final banks = await commands.bankNamesForTransactions(user);
      if (!mounted ||
          request != _request ||
          context.read<AuthCubit>().state.userId != user) {
        return;
      }
      setState(() {
        _rows = rows;
        _banks = banks;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _change(TrashedTransaction row, {bool permanent = false}) async {
    if (_working) return;
    final l = AppLocalizations.s(context);
    final user = context.read<AuthCubit>().state.userId;
    if (user == null || row.transaction.userId != user) return;
    if (permanent) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l['transactionDeleteForeverTitle']),
          content: Text(l['transactionDeleteForeverBody']),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(l['cancel']),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(l['transactionDeleteForever']),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          context.read<AuthCubit>().state.userId != user) {
        return;
      }
    }
    setState(() => _working = true);
    try {
      final commands = context.read<TransactionCommandsCubit>();
      if (permanent) {
        await commands.permanentlyDeleteTransaction(row.transaction.id);
      } else {
        await commands.restoreTransaction(row.transaction.id);
      }
      if (mounted && context.read<AuthCubit>().state.userId == user) {
        await _reload();
      }
    } catch (_) {
      if (mounted && context.read<AuthCubit>().state.userId == user) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l['saveFailed'])));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.s(context);
    final cards = context.watch<CardsCubit>().state.value ?? const [];
    final owner = context.watch<AuthCubit>().state.userId;
    return BlocListener<AuthCubit, AuthenticationState>(
      listenWhen: (before, after) => before.userId != after.userId,
      listener: (_, _) => _reload(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(l['transactionTrash']),
          actions: [
            IconButton(
              tooltip: l['retry'],
              onPressed: _loading || _working ? null : _reload,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _loading || owner != _owner
            ? const Center(child: CircularProgressIndicator())
            : _failed
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l['errorLoading']),
                    TextButton(onPressed: _reload, child: Text(l['retry'])),
                  ],
                ),
              )
            : RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(l['transactionTrashHelp']),
                    const SizedBox(height: 20),
                    if (_working) const LinearProgressIndicator(),
                    if (_rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: Text(l['transactionTrashEmpty'])),
                      ),
                    for (final row in _rows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TransactionCard(
                              transaction: row.transaction,
                              bankName:
                                  _banks[row.transaction.id] ??
                                  cards
                                      .where(
                                        (c) => c.id == row.transaction.cardId,
                                      )
                                      .firstOrNull
                                      ?.bankName,
                              isCredit:
                                  row.transaction.type.isIncoming ||
                                  row.transaction.type ==
                                      TransactionType.reversal,
                              icon: Icons.receipt_long_rounded,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              l.t('transactionDeletedAt', {
                                'date': DateFormat.yMd(
                                  l.locale.languageCode,
                                ).add_Hm().format(row.deletedAt.toLocal()),
                              }),
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                TextButton.icon(
                                  onPressed: _working
                                      ? null
                                      : () => _change(row),
                                  icon: const Icon(
                                    Icons.restore_from_trash_outlined,
                                  ),
                                  label: Text(l['transactionRestore']),
                                ),
                                TextButton.icon(
                                  onPressed: _working
                                      ? null
                                      : () => _change(row, permanent: true),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.red,
                                  ),
                                  icon: const Icon(
                                    Icons.delete_forever_outlined,
                                  ),
                                  label: Text(l['transactionDeleteForever']),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
