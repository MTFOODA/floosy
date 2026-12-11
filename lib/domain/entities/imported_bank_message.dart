class ImportedBankMessage {
  final String id;
  final String sender;
  final String body;
  final DateTime receivedAt;
  final bool needsReview;

  const ImportedBankMessage({
    required this.id,
    required this.sender,
    required this.body,
    required this.receivedAt,
    this.needsReview = false,
  });
}

class BankMessageInbox {
  final bool enabled;
  final List<ImportedBankMessage> messages;
  final int accepted, filtered, duplicates, processed;
  final DateTime? lastReceivedAt, lastQueuedAt, lastTestAt, lastProcessedAt;

  const BankMessageInbox({
    required this.enabled,
    required this.messages,
    this.accepted = 0,
    this.filtered = 0,
    this.duplicates = 0,
    this.processed = 0,
    this.lastReceivedAt,
    this.lastQueuedAt,
    this.lastTestAt,
    this.lastProcessedAt,
  });
}
