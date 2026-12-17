import 'transaction_model.dart';

class TrashedTransaction {
  final Transaction transaction;
  final DateTime deletedAt;
  const TrashedTransaction(this.transaction, this.deletedAt);
}
