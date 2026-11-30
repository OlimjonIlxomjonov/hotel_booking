import 'package:postgres/postgres.dart';

import '../notifications.dart';

abstract interface class Inbox {
  Future<bool> seen(int noteId);

  Future<void> remember(int noteId);
}

class PostgresInbox implements Inbox {
  PostgresInbox(this._db);

  final Session _db;

  @override
  Future<bool> seen(int noteId) async => (await _db.execute(
          Sql.named('SELECT 1 FROM notification_inbox WHERE note_id = @id'),
          parameters: {'id': noteId}))
      .isNotEmpty;

  @override
  Future<void> remember(int noteId) => _db.execute(
      Sql.named('INSERT INTO notification_inbox (note_id) VALUES (@id) ON CONFLICT DO NOTHING'),
      parameters: {'id': noteId});
}

class ConfirmationConsumer {
  ConfirmationConsumer(this._inbox, this._sender);

  final Inbox _inbox;
  final NotificationSender _sender;

  Future<bool> handle(int noteId, Confirmation confirmation) async {
    if (await _inbox.seen(noteId)) return false;
    await _sender.sendConfirmation(confirmation);
    await _inbox.remember(noteId);
    return true;
  }
}
