import 'package:drift/drift.dart';
import '../database/app_database.dart' as db;

// Keep original rows and movements for exact restoration, but omit their
// effects while the owning transaction is in Trash. Null/unlinked legacy
// references keep their previous behavior.
Expression<bool> visibleTransactionLink(
  db.AppDatabase database,
  Expression<String> id,
) => notExistsQuery(
  database.select(database.transactions)
    ..where((t) => t.id.equalsExp(id) & t.deletedAt.isNotNull()),
);

Expression<bool> visibleExpenseLink(
  db.AppDatabase database,
  Expression<String> id,
) => notExistsQuery(
  database.select(database.expenses).join([
    innerJoin(
      database.transactions,
      database.transactions.id.equalsExp(database.expenses.transactionId),
    ),
  ])..where(
    database.expenses.id.equalsExp(id) &
        database.transactions.deletedAt.isNotNull(),
  ),
);

Expression<bool> visibleMovement(
  db.AppDatabase database,
  Expression<String> referenceType,
  Expression<String> referenceId,
) =>
    (referenceType.isNull() |
        referenceType.equals('transaction').not() |
        visibleTransactionLink(database, referenceId)) &
    (referenceType.isNull() |
        referenceType.equals('expense').not() |
        visibleExpenseLink(database, referenceId));
