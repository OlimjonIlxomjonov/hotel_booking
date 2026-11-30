library;

import 'package:redis/redis.dart' show Command, RedisError;

class Delivery {
  const Delivery(this.entryId, this.noteId, this.payload);

  final String entryId;
  final int noteId;
  final String payload;
}

abstract interface class Broker {
  Future<void> publish(String topic, int noteId, String payload);
}

class RedisStreamBroker implements Broker {
  RedisStreamBroker(this._redis);

  final Command _redis;

  @override
  Future<void> publish(String topic, int noteId, String payload) =>
      _redis.send_object(['XADD', topic, '*', 'note', '$noteId', 'payload', payload]);

  Future<void> createGroup(String topic, String group) async {
    try {
      await _redis.send_object(['XGROUP', 'CREATE', topic, group, '0', 'MKSTREAM']);
    } on RedisError catch (error) {
      if (!'$error'.contains('BUSYGROUP')) rethrow;
    }
  }

  Future<List<Delivery>> read(String topic, String group, String consumer,
      {required bool pending}) async {
    final reply = await _redis.send_object([
      'XREADGROUP', 'GROUP', group, consumer, 'COUNT', '100', //
      'STREAMS', topic, pending ? '0' : '>',
    ]);
    if (reply is! List || reply.isEmpty) return const [];
    final stream = reply.first;
    if (stream is! List || stream.length < 2 || stream[1] is! List) return const [];
    final deliveries = <Delivery>[];
    for (final entry in (stream[1] as List).cast<List>()) {
      if (entry[1] is! List) continue;
      final fields = (entry[1] as List).cast<String>();
      final values = {for (var i = 0; i < fields.length; i += 2) fields[i]: fields[i + 1]};
      deliveries.add(Delivery(entry[0] as String, int.parse(values['note']!), values['payload']!));
    }
    return deliveries;
  }

  Future<void> ack(String topic, String group, String entryId) =>
      _redis.send_object(['XACK', topic, group, entryId]);

  Future<int> length(String topic) async => await _redis.send_object(['XLEN', topic]) as int;
}
