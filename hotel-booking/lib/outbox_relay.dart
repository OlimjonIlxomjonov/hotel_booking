library;

import 'package:postgres/postgres.dart';

import 'broker.dart';

class OutboxRow {
  const OutboxRow(this.id, this.topic, this.payload);

  final int id;
  final String topic;
  final String payload;
}

abstract interface class Outbox {
  Future<List<OutboxRow>> unsent(int limit);

  Future<void> markSent(int id);
}

class PostgresOutbox implements Outbox {
  PostgresOutbox(this._db);

  final Session _db;

  @override
  Future<List<OutboxRow>> unsent(int limit) async => [
        for (final [id, topic, payload] in await _db.execute(
            Sql.named('SELECT id, topic, payload::text FROM outbox '
                'WHERE sent_at IS NULL ORDER BY id LIMIT @limit'),
            parameters: {'limit': limit}))
          OutboxRow(id as int, topic as String, payload as String),
      ];

  @override
  Future<void> markSent(int id) => _db.execute(
      Sql.named('UPDATE outbox SET sent_at = now() WHERE id = @id AND sent_at IS NULL'),
      parameters: {'id': id});
}

class OutboxRelay {
  OutboxRelay(this._outbox, this._broker);

  final Outbox _outbox;
  final Broker _broker;

  Future<int> relayOnce({Future<void> Function(OutboxRow row)? afterPublish}) async {
    final rows = await _outbox.unsent(100);
    for (final row in rows) {
      await _broker.publish(row.topic, row.id, row.payload);
      await afterPublish?.call(row);
      await _outbox.markSent(row.id);
    }
    return rows.length;
  }
}
