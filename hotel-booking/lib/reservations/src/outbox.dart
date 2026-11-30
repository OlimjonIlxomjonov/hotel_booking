import 'package:hotel_booking/notifications/notifications.dart';
import 'package:postgres/postgres.dart';

const reservationConfirmed = 'ReservationConfirmed';

class OutboxNotificationSender implements NotificationSender {
  OutboxNotificationSender(this._db);

  final Session _db;

  @override
  Future<void> sendConfirmation(Confirmation confirmation) => _db.execute(
      Sql.named('INSERT INTO outbox (topic, payload) VALUES (@topic, @payload:jsonb)'),
      parameters: {'topic': reservationConfirmed, 'payload': confirmation.toJson()});
}
