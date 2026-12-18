import 'item_model.dart';
import 'recurring_item.dart';

/// The model proposes operations. Only the app can validate and execute them.
class AssistantReply {
  final String text;
  final AssistantOperation? operation;
  const AssistantReply(this.text, [this.operation]);

  factory AssistantReply.fromJson(Map<String, dynamic> json) {
    final text = json['text'];
    if (text is! String || text.length > 12000) {
      throw const FormatException('Invalid assistant response');
    }
    final raw = json['operation'];
    final operation = raw == null
        ? null
        : AssistantOperation.fromJson(Map<String, dynamic>.from(raw as Map));
    if (text.trim().isEmpty && operation == null) {
      throw const FormatException('Empty assistant response');
    }
    return AssistantReply(text.trim(), operation);
  }
}

class AssistantOperation {
  final String name;
  final Map<String, dynamic> arguments;
  static const names = {
    'statistics',
    'recent_transactions',
    'create_transaction',
    'create_item',
    'schedule_item',
    'generate_item_image',
    'update_card_appearance',
    'configure_card_credit',
    'add_card_balance',
    'set_card_balance',
    'configure_salary',
  };
  AssistantOperation(this.name, Map<String, dynamic> arguments)
    : arguments = Map.unmodifiable(arguments) {
    if (!names.contains(name)) throw const FormatException('Unknown operation');
  }
  factory AssistantOperation.fromJson(Map<String, dynamic> json) =>
      AssistantOperation(
        json['name'] as String,
        Map<String, dynamic>.from(json['arguments'] as Map),
      );
  Map<String, dynamic> toJson() => {'name': name, 'arguments': arguments};
}

class AssistantClarification implements Exception {
  final String arabic, english;
  const AssistantClarification(this.arabic, this.english);
  String message(bool ar) => ar ? arabic : english;
}

class AssistantExecutionReceipt {
  final String arabic, english;
  final Item? committedItem;
  final RecurringItem? committedSchedule;
  const AssistantExecutionReceipt(
    this.arabic,
    this.english, {
    this.committedItem,
    this.committedSchedule,
  });
  String message(bool ar) => ar ? arabic : english;
}

enum AssistantFailure {
  unavailable,
  notConfigured,
  rateLimited,
  signedOut,
  invalidResponse,
  imageNotConfigured,
  timedOut,
  providerBusy,
  imageUnavailable,
  responseBlocked,
}

class AssistantException implements Exception {
  final AssistantFailure reason;
  const AssistantException(this.reason);
}
