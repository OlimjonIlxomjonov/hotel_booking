import 'package:postgres/postgres.dart';

import '../payments.dart';

class PostgresDepositStore {
  PostgresDepositStore(this._db);

  final Session _db;

  Future<void> save(String reservationId, int amountCents, PaymentStatus status) => _db.execute(
      Sql.named('INSERT INTO deposits (reservation_id, amount_cents, status) '
          'VALUES (@id, @amount, @status)'),
      parameters: {
        'id': reservationId,
        'amount': amountCents,
        'status': status == PaymentStatus.paid ? 'Paid' : 'Declined',
      });
}
