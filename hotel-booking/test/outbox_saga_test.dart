import 'dart:convert';

import 'package:hotel_booking/broker.dart';
import 'package:hotel_booking/notifications/notifications.dart';
import 'package:hotel_booking/notifications/src/email.dart';
import 'package:hotel_booking/notifications/src/inbox.dart';
import 'package:hotel_booking/outbox_relay.dart';
import 'package:hotel_booking/payments/payments.dart';
import 'package:hotel_booking/payments/src/simulated.dart';
import 'package:hotel_booking/saga.dart';
import 'package:hotel_booking/version_vector.dart';
import 'package:test/test.dart';

class MemoryOutbox implements Outbox {
  final Map<int, ({String topic, String payload, int marks})> rows = {};

  void add(int id, String topic, String payload) =>
      rows[id] = (topic: topic, payload: payload, marks: 0);

  @override
  Future<List<OutboxRow>> unsent(int limit) async => [
        for (final MapEntry(key: id, value: row) in rows.entries)
          if (row.marks == 0) OutboxRow(id, row.topic, row.payload),
      ];

  @override
  Future<void> markSent(int id) async {
    final row = rows[id]!;
    rows[id] = (topic: row.topic, payload: row.payload, marks: row.marks + 1);
  }
}

class MemoryBroker implements Broker {
  final List<({int noteId, String payload})> published = [];

  @override
  Future<void> publish(String topic, int noteId, String payload) async =>
      published.add((noteId: noteId, payload: payload));
}

class MemoryInbox implements Inbox {
  final List<int> handled = [];

  @override
  Future<bool> seen(int noteId) async => handled.contains(noteId);

  @override
  Future<void> remember(int noteId) async => handled.add(noteId);
}

class MemorySagaLog implements SagaLog {
  final List<String> entries = [];
  final Map<String, ({String status, String? step, String? error})> runs = {};

  @override
  Future<void> started(String runId) async => runs[runId] = (status: 'Running', step: null, error: null);

  @override
  Future<void> record(String runId, String step, String outcome) async =>
      entries.add('$step: $outcome');

  @override
  Future<void> finish(String runId, String status, {String? step, String? error}) async =>
      runs[runId] = (status: status, step: step, error: error);

  @override
  Future<List<StuckRun>> inTray() async => [
        for (final MapEntry(key: id, value: run) in runs.entries)
          if (run.status == 'NeedsAttention') (id: id, step: run.step!, error: run.error!),
      ];
}

final note = jsonEncode(Confirmation('R101', 'maya@example.com', 'R7', DateTime.utc(2026, 11, 12),
        DateTime.utc(2026, 11, 14))
    .toJson());

List<SagaStep> bookingSaga(List<String> done, PaymentService payments, int amountCents,
        {bool channelFails = false}) =>
    [
      SagaStep('reserve room', () async => done.add('R101 Confirmed'),
          () async => done.add('R101 Cancelled')),
      SagaStep('take deposit', () async {
        if (payments.takeDeposit('R101', amountCents) != PaymentStatus.paid) {
          throw StateError('deposit declined');
        }
      }, () async => payments.refund('R101')),
      SagaStep('tell the channel manager', () async {
        if (channelFails) throw StateError('channel manager is down');
      }),
    ];

void main() {
  test('a relay killed after publishing sends the note again, and the guest gets one email',
      () async {
    final outbox = MemoryOutbox()..add(9001, 'ReservationConfirmed', note);
    final broker = MemoryBroker();

    await expectLater(
        OutboxRelay(outbox, broker).relayOnce(
            afterPublish: (row) async => throw StateError('the relay was killed')),
        throwsStateError);
    expect((await outbox.unsent(10)).map((row) => row.id), [9001],
        reason: 'published, but never marked');

    await OutboxRelay(outbox, broker).relayOnce();
    expect(broker.published.map((message) => message.noteId), [9001, 9001]);
    expect(outbox.rows[9001]!.marks, 1, reason: 'the row is marked sent once');

    final email = EmailNotificationSender();
    final inbox = MemoryInbox();
    final consumer = ConfirmationConsumer(inbox, email);
    for (final message in broker.published) {
      await consumer.handle(message.noteId,
          Confirmation.fromJson(jsonDecode(message.payload) as Map<String, dynamic>));
    }
    expect(email.sent, 1);
    expect(inbox.handled, [9001]);
  });

  test('a saga whose steps all succeed is completed', () async {
    final log = MemorySagaLog();
    final done = <String>[];
    final status = await SagaCoordinator(log)
        .run('saga-R101', bookingSaga(done, SimulatedPaymentService(), 3000));

    expect(status, 'Completed');
    expect(done, ['R101 Confirmed']);
    expect(log.entries,
        ['reserve room: done', 'take deposit: done', 'tell the channel manager: done']);
  });

  test('a declined deposit cancels the room it held', () async {
    final log = MemorySagaLog();
    final done = <String>[];
    final status = await SagaCoordinator(log)
        .run('saga-R101', bookingSaga(done, SimulatedPaymentService(), 0));

    expect(status, 'Compensated');
    expect(done, ['R101 Confirmed', 'R101 Cancelled']);
    expect(await log.inTray(), isEmpty);
  });

  test('a refund that fails lands in the in-tray', () async {
    final log = MemorySagaLog();
    final done = <String>[];
    final status = await SagaCoordinator(log).run(
        'saga-R101',
        bookingSaga(done, SimulatedPaymentService(refundsFail: true), 3000,
            channelFails: true));

    expect(status, 'NeedsAttention');
    expect(done, ['R101 Confirmed'], reason: 'the saga stops at the failed refund');
    final stuck = await log.inTray();
    expect(stuck.single.id, 'saga-R101');
    expect(stuck.single.step, 'undo take deposit');
  });

  test('version vectors tell before, after, equal and concurrent apart', () {
    const desk1 = VersionVector({'desk': 1});
    final desk2 = desk1.bump('desk');
    final web = desk1.bump('web');

    expect(desk1.compare(desk2), Order.before);
    expect(desk2.compare(desk1), Order.after);
    expect(desk2.compare(VersionVector({'desk': 2})), Order.equal);
    expect(desk2.compare(web), Order.concurrent);
  });

  test('two concurrent edits are reported as a clash, not decided by a clock', () {
    final start = [const Version('Late check-in', VersionVector({'desk': 1}))];
    final context = contextOf(start);

    final desk = applyWrite(start, Version('Late check-in, 23:00', context.bump('desk')));
    expect(desk.outcome, WriteOutcome.accepted);

    final web = applyWrite(desk.kept, Version('Baby cot, please', context.bump('web')));
    expect(web.outcome, WriteOutcome.clash);
    expect(web.kept.map((version) => version.text), ['Late check-in, 23:00', 'Baby cot, please']);

    final resolved = applyWrite(web.kept,
        Version('Late check-in 23:00 and a baby cot', contextOf(web.kept).bump('desk')));
    expect(resolved.outcome, WriteOutcome.accepted);
    expect(resolved.kept.single.vector.toJson(), {'desk': 3, 'web': 1});
  });

  test('a write based on an old version is refused as stale', () {
    final stored = [const Version('Late check-in, 23:00', VersionVector({'desk': 2}))];
    final old = applyWrite(stored, const Version('Late check-in', VersionVector({'desk': 1})));

    expect(old.outcome, WriteOutcome.stale);
    expect(old.kept, stored);
  });
}
