import 'dart:io';

import 'package:hotel_booking/notifications/notifications.dart';
import 'package:hotel_booking/payments/payments.dart';
import 'package:hotel_booking/payments/src/simulated.dart';
import 'package:hotel_booking/reservations/reservations.dart';
import 'package:hotel_booking/reservations/src/outbox.dart';
import 'package:hotel_booking/reservations/src/postgres_store.dart';
import 'package:hotel_booking/rooms/rooms.dart';
import 'package:hotel_booking/rooms/src/postgres_catalog.dart';
import 'package:hotel_booking/saga.dart';
import 'package:postgres/postgres.dart' hide DateRange;

class NoMessageYet implements NotificationSender {
  @override
  void sendConfirmation(Confirmation confirmation) {}
}

final hotel = Pool.withEndpoints([
  Endpoint(
    host: 'localhost',
    port: int.parse(Platform.environment['HOTEL_DB_PORT'] ?? '5432'),
    database: 'hotel',
    username: 'hotel',
    password: 'hotel',
  ),
], settings: PoolSettings(sslMode: SslMode.disable));
late final List<Room> rooms;

Future<String> bookingSaga(
  String guestName,
  Room room,
  DateTime from,
  int depositCents, {
  bool channelManagerDown = false,
  bool refundsFail = false,
}) async {
  final payments = SimulatedPaymentService(refundsFail: refundsFail);
  final guest = Guest(guestName, '${guestName.toLowerCase()}@example.com');
  final stay = DateRange(from, from.add(const Duration(days: 2)));
  late String id;

  final steps = [
    SagaStep(
      'reserve room',
      () async {
        final result = await hotel.runTx(
          (tx) => BookingService(
            rooms,
            PostgresReservationStore(tx, rooms),
            NoMessageYet(),
          ).reserve(guest, room, stay),
        );
        if (result.outcome != 'Accepted') throw StateError('room ${result.outcome}');
        id = result.reservationId!;
      },
      () async {
        await hotel.runTx((tx) async {
          final store = PostgresReservationStore(tx, rooms);
          await BookingService(rooms, store, NoMessageYet()).cancel(id);
          await store.saveChanges();
        });
      },
    ),
    SagaStep('take deposit', () async {
      if (payments.takeDeposit(id, depositCents) != PaymentStatus.paid) {
        throw StateError('deposit of $depositCents declined');
      }
    }, () async => payments.refund(id)),
    SagaStep('tell the channel manager', () async {
      if (channelManagerDown) throw StateError('channel manager is down');
    }),
    SagaStep('confirm to the guest', () async {
      await hotel.runTx(
        (tx) => OutboxNotificationSender(
          tx,
        ).sendConfirmation(Confirmation(id, guest.email, room.number, stay.checkIn, stay.checkOut)),
      );
    }),
  ];
  final status = await SagaCoordinator(PostgresSagaLog(hotel)).run('saga-$guestName', steps);
  print('saga-$guestName: $status');
  return status;
}

Future<void> main() async {
  rooms = await PostgresRoomCatalog(hotel).all();
  final r7 = rooms.firstWhere((room) => room.number == 'R7');
  final r8 = rooms.firstWhere((room) => room.number == 'R8');

  await bookingSaga('Aziz', r7, DateTime.utc(2027, 3, 1), 3000);
  await bookingSaga('Bekzod', r7, DateTime.utc(2027, 3, 5), 0);
  await bookingSaga(
    'Dilnoza',
    r8,
    DateTime.utc(2027, 3, 10),
    3000,
    channelManagerDown: true,
    refundsFail: true,
  );

  print('\nsaga log');
  for (final [run, step, outcome] in await hotel.execute(
    'SELECT run_id, step, outcome FROM saga_log ORDER BY at',
  )) {
    print('  $run | $step | $outcome');
  }
  print('\nin-tray (needs a person)');
  for (final stuck in await PostgresSagaLog(hotel).inTray()) {
    print('  ${stuck.id} stopped at "${stuck.step}": ${stuck.error}');
  }
  await hotel.close();
}
