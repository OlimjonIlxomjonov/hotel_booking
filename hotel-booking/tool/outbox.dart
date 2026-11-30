import 'dart:convert';
import 'dart:io';

import 'package:hotel_booking/broker.dart';
import 'package:hotel_booking/notifications/notifications.dart';
import 'package:hotel_booking/notifications/src/email.dart';
import 'package:hotel_booking/notifications/src/inbox.dart';
import 'package:hotel_booking/notifications/src/queued.dart';
import 'package:hotel_booking/outbox_relay.dart';
import 'package:hotel_booking/reservations/reservations.dart';
import 'package:hotel_booking/reservations/src/outbox.dart';
import 'package:hotel_booking/reservations/src/postgres_store.dart';
import 'package:hotel_booking/rooms/src/postgres_catalog.dart';
import 'package:postgres/postgres.dart' hide DateRange;
import 'package:redis/redis.dart';

const group = 'email';
final env = Platform.environment;
final hotel = Pool.withEndpoints([
  Endpoint(
    host: 'localhost',
    port: int.parse(env['HOTEL_DB_PORT'] ?? '5432'),
    database: 'hotel',
    username: 'hotel',
    password: 'hotel',
  ),
], settings: PoolSettings(sslMode: SslMode.disable));

Future<RedisStreamBroker> broker() async => RedisStreamBroker(
  await RedisConnection().connect('localhost', int.parse(env['HOTEL_BROKER_PORT'] ?? '6380')),
);

Future<void> lost() async {
  final rooms = await PostgresRoomCatalog(hotel).all();
  final queue = QueuedNotificationSender(EmailNotificationSender(sendSeconds: 1));
  final result = await hotel.runTx(
    (tx) => BookingService(rooms, PostgresReservationStore(tx, rooms), queue).reserve(
      const Guest('Lola', 'lola@example.com'),
      rooms.first,
      DateRange(DateTime.utc(2027, 2, 1), DateTime.utc(2027, 2, 3)),
    ),
  );
  final counts = queue.counts();
  print(
    'Booked: $result. Email queued in memory: accepted=${counts.accepted} completed=${counts.completed}',
  );
  print('Killing the app before the worker sends it.');
  Process.killPid(pid, ProcessSignal.sigkill);
  await Future<void>.delayed(const Duration(seconds: 5));
}

Future<void> book() async {
  final rooms = await PostgresRoomCatalog(hotel).all();
  final result = await hotel.runTx(
    (tx) => BookingService(rooms, PostgresReservationStore(tx, rooms), OutboxNotificationSender(tx))
        .reserve(
          const Guest('Lola', 'lola@example.com'),
          rooms.first,
          DateRange(DateTime.utc(2027, 2, 5), DateTime.utc(2027, 2, 7)),
        ),
  );
  print('Booked: $result. The confirmation is an outbox row in the same transaction.');
}

Future<void> relay({required bool crash}) async {
  final sent = await OutboxRelay(PostgresOutbox(hotel), await broker()).relayOnce(
    afterPublish: !crash
        ? null
        : (row) async {
            print(
              'Published note ${row.id} to the broker. Killing the relay before it marks it sent.',
            );
            Process.killPid(pid, ProcessSignal.sigkill);
            await Future<void>.delayed(const Duration(seconds: 5));
          },
  );
  print('Relayed $sent note(s).');
}

Future<void> emailWorker() async {
  final streams = await broker();
  await streams.createGroup(reservationConfirmed, group);
  final email = EmailNotificationSender();
  final consumer = ConfirmationConsumer(PostgresInbox(hotel), email);
  for (final pending in [true, false]) {
    for (final delivery in await streams.read(
      reservationConfirmed,
      group,
      'worker-1',
      pending: pending,
    )) {
      final sent = await consumer.handle(
        delivery.noteId,
        Confirmation.fromJson(jsonDecode(delivery.payload) as Map<String, dynamic>),
      );
      print(
        'note ${delivery.noteId} (${delivery.entryId}): '
        '${sent ? 'email sent' : 'already handled, skipped'}',
      );
      await streams.ack(reservationConfirmed, group, delivery.entryId);
    }
  }
  print('Emails sent by this worker: ${email.sent}');
}

Future<void> status() async {
  for (final [id, sentAt] in await hotel.execute('SELECT id, sent_at FROM outbox ORDER BY id')) {
    print('outbox $id: ${sentAt == null ? 'unsent' : 'sent'}');
  }
  print(
    'broker stream $reservationConfirmed: ${await (await broker()).length(reservationConfirmed)} message(s)',
  );
  final handled = await hotel.execute('SELECT note_id FROM notification_inbox ORDER BY note_id');
  print('inbox (handled note ids): ${handled.map((row) => row.first).toList()}');
}

Future<void> main(List<String> args) async {
  switch (args.isEmpty ? 'status' : args.first) {
    case 'lost':
      await lost();
    case 'book':
      await book();
    case 'relay':
      await relay(crash: args.contains('--crash-after-publish'));
    case 'email-worker':
      await emailWorker();
    default:
      await status();
  }
  await hotel.close();
  exit(0);
}
