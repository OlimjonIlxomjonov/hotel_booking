library;

import 'dart:async';

class Confirmation {
  const Confirmation(this.reservationId, this.guestEmail, this.roomNumber, this.checkIn, this.checkOut);

  final String reservationId;
  final String guestEmail;
  final String roomNumber;
  final DateTime checkIn;
  final DateTime checkOut;

  Map<String, String> toJson() => {
        'reservationId': reservationId,
        'guestEmail': guestEmail,
        'roomNumber': roomNumber,
        'checkIn': checkIn.toIso8601String().substring(0, 10),
        'checkOut': checkOut.toIso8601String().substring(0, 10),
      };

  factory Confirmation.fromJson(Map<String, dynamic> json) => Confirmation(
      json['reservationId'] as String,
      json['guestEmail'] as String,
      json['roomNumber'] as String,
      DateTime.parse('${json['checkIn']}T00:00:00Z'),
      DateTime.parse('${json['checkOut']}T00:00:00Z'));
}

class NotificationCounts {
  const NotificationCounts(this.accepted, this.rejected, this.completed, this.queued);

  final int accepted;
  final int rejected;
  final int completed;
  final int queued;
}

abstract interface class NotificationSender {
  FutureOr<void> sendConfirmation(Confirmation confirmation);
}

abstract interface class CountingNotificationSender implements NotificationSender {
  NotificationCounts counts();
}
