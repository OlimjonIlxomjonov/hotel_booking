import '../payments.dart';

class SimulatedPaymentService implements PaymentService {
  SimulatedPaymentService({this.refundsFail = false});

  final bool refundsFail;
  final Set<String> paid = {};
  final Set<String> refunded = {};

  @override
  PaymentStatus takeDeposit(String reservationId, int amountCents) {
    if (amountCents <= 0) return PaymentStatus.declined;
    paid.add(reservationId);
    return PaymentStatus.paid;
  }

  @override
  void refund(String reservationId) {
    if (refundsFail) throw StateError('the card provider refused the refund for $reservationId');
    if (!paid.contains(reservationId)) throw StateError('no paid deposit for $reservationId');
    refunded.add(reservationId);
  }
}
