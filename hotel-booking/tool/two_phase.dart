import 'dart:io';

import 'package:hotel_booking/payments/payments.dart';
import 'package:hotel_booking/payments/src/postgres_deposits.dart';
import 'package:hotel_booking/reservations/reservations.dart';
import 'package:hotel_booking/reservations/src/postgres_store.dart';
import 'package:hotel_booking/rooms/rooms.dart';
import 'package:hotel_booking/rooms/src/postgres_catalog.dart';
import 'package:hotel_booking/two_phase.dart';
import 'package:postgres/postgres.dart' hide DateRange;

final port = int.parse(Platform.environment['HOTEL_DB_PORT'] ?? '5432');
Endpoint endpoint(String database) => Endpoint(
    host: 'localhost', port: port, database: database, username: 'hotel', password: 'hotel');
final settings = PoolSettings(sslMode: SslMode.disable);
final hotel = Pool.withEndpoints([endpoint('hotel')], settings: settings);
final payments = Pool.withEndpoints([endpoint('payments')], settings: settings);
final log = FileDecisionLog(File('coordinator-decisions.log'));
late final List<Room> rooms;

DateRange night(DateTime day) => DateRange(day, day.add(const Duration(days: 1)));

Future<String> newId() => PostgresReservationStore(hotel, rooms).nextReservationId();

Future<void> naive(String id, Room room, DateRange stay, int amountCents) async {
  await hotel.runTx((tx) => PostgresReservationStore(tx, rooms)
      .save(Reservation(id, const Guest('Maya', 'maya@example.com'), room, stay)));
  await payments
      .runTx((tx) => PostgresDepositStore(tx).save(id, amountCents, PaymentStatus.paid));
}

Connection? hotelConnection;
Connection? paymentsConnection;

List<PostgresParticipant> participants(String id, Room room, DateRange stay, int amountCents) => [
      PostgresParticipant(
          'bookings',
          endpoint('hotel'),
          (session) => PostgresReservationStore(session, rooms)
              .save(Reservation(id, const Guest('Maya', 'maya@example.com'), room, stay)),
          connection: hotelConnection),
      PostgresParticipant('payments', endpoint('payments'),
          (session) => PostgresDepositStore(session).save(id, amountCents, PaymentStatus.paid),
          connection: paymentsConnection),
    ];

Future<bool> twoPhase(String id, Room room, DateRange stay, int amountCents,
    {Future<void> Function()? afterDecision}) async {
  final both = participants(id, room, stay, amountCents);
  try {
    return await TwoPhaseCoordinator(log).run('booking-$id', both, afterDecision: afterDecision);
  } finally {
    for (final participant in both) {
      await participant.close();
    }
  }
}

Future<String> state(String id) async {
  final booking = await hotel.execute(Sql.named('SELECT status FROM reservations WHERE id = @id'),
      parameters: {'id': id});
  final deposit = await payments.execute(
      Sql.named('SELECT amount_cents, status FROM deposits WHERE reservation_id = @id'),
      parameters: {'id': id});
  final b = booking.isEmpty ? 'no booking' : 'booking ${booking.first.first}';
  final d = deposit.isEmpty ? 'no deposit' : 'deposit ${deposit.first[0]} ${deposit.first[1]}';
  return '$id: $b, $d';
}

Future<void> main(List<String> args) async {
  rooms = await PostgresRoomCatalog(hotel).all();
  final r7 = rooms.firstWhere((room) => room.number == 'R7');
  final r8 = rooms.firstWhere((room) => room.number == 'R8');
  final mode = args.isEmpty ? 'naive' : args.first;

  switch (mode) {
    case 'naive':
      final id = await newId();
      try {
        await naive(id, r7, night(DateTime.utc(2026, 12, 20)), 0);
      } on ServerException catch (error) {
        print('The payment failed after the booking committed: ${error.message}');
      }
      print(await state(id));
    case '2pc-fail':
      final id = await newId();
      try {
        final committed = await twoPhase(id, r7, night(DateTime.utc(2026, 12, 21)), 0);
        print('Committed: $committed');
      } on ServerException catch (error) {
        print('Failed: ${error.message}');
      }
      print(await state(id));
      print('Decision log: booking-$id ${(await log.read('booking-$id'))?.name}');
    case '2pc':
      final id = await newId();
      final committed = await twoPhase(id, r7, night(DateTime.utc(2026, 12, 22)), 3000);
      print('Committed: $committed');
      print(await state(id));
    case 'measure':
      final runs = args.length > 1 ? int.parse(args[1]) : 100;
      final connection = ConnectionSettings(sslMode: SslMode.disable);
      hotelConnection = await Connection.open(endpoint('hotel'), settings: connection);
      paymentsConnection = await Connection.open(endpoint('payments'), settings: connection);
      await newId();
      await hotel.execute('SELECT 1');
      await payments.execute('SELECT 1');
      final naiveWatch = Stopwatch();
      final twoPhaseWatch = Stopwatch();
      for (var i = 0; i < runs; i++) {
        final stay = night(DateTime.utc(2027, 1, 1).add(Duration(days: i)));
        final first = await newId();
        naiveWatch.start();
        await naive(first, r7, stay, 3000);
        naiveWatch.stop();
        final second = await newId();
        twoPhaseWatch.start();
        await twoPhase(second, r8, stay, 3000);
        twoPhaseWatch.stop();
      }
      String ms(Stopwatch watch) => (watch.elapsedMicroseconds / runs / 1000).toStringAsFixed(2);
      print('$runs bookings with a deposit each');
      print('Two local commits, one after another: ${ms(naiveWatch)} ms per booking');
      print('Two-phase commit (prepare, log, commit): ${ms(twoPhaseWatch)} ms per booking');
      await hotelConnection!.close();
      await paymentsConnection!.close();
    case 'crash':
      final id = await newId();
      print('Preparing booking-$id on both databases...');
      await twoPhase(id, r7, night(DateTime.utc(2026, 12, 24)), 3000, afterDecision: () async {
        print('Both prepared; decision written: booking-$id commit. Killing the coordinator now.');
        Process.killPid(pid, ProcessSignal.sigkill);
        await Future<void>.delayed(const Duration(seconds: 5));
      });
    default:
      stderr.writeln('modes: naive, 2pc-fail, 2pc, measure [runs], crash');
      exitCode = 64;
  }
  await hotel.close();
  await payments.close();
}
