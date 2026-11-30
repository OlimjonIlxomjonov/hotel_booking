# An outbox, a saga, and a clash you can see

Run on our laptop: PostgreSQL 15 (primary 5434, replica 5433), Redis 8 as the message broker on port
6380 (the `broker` service in docker-compose.yml), `HOTEL_DB_PORT=5434`.

## 1. A booking whose confirmation is never sent

The P10 design keeps the confirmation in an in-memory queue. `dart run tool/outbox.dart lost` books
through BookingService with the queued sender, then the process is killed (SIGKILL) before the worker
sends the email:

```
Booked: Accepted R101. Email queued in memory: accepted=1 completed=0
Killing the app before the worker sends it.
exit 137

R101|Lola|Confirmed
```

R101 is in the database and nothing anywhere remembers that Lola is owed an email.

## 2. The outbox: the confirmation is a row in the booking's transaction

The app's unit of work now gives BookingService an `OutboxNotificationSender` on the same transaction,
so the booking and its confirmation are committed together, or neither is:

```
POST /reservations (Maya, R7, 12–14 Nov)  ->  201 {"id":"R102",...}

9001 | ReservationConfirmed | {"checkIn": "2026-11-12", "checkOut": "2026-11-14", "guestEmail": "maya@example.com", "roomNumber": "R7", "reservationId": "R102"} | (sent_at empty)
```

## 3. The relay publishes before it marks, and is killed in between

```
$ dart run tool/outbox.dart relay --crash-after-publish
Published note 9001 to the broker. Killing the relay before it marks it sent.
exit 137
outbox 9001: unsent
broker stream ReservationConfirmed: 1 message(s)

$ dart run tool/outbox.dart relay
Relayed 1 note(s).
outbox 9001: sent
broker stream ReservationConfirmed: 2 message(s)
```

Publishing first and marking second means a crash can only cause a duplicate, never a loss. Marking
first would turn the same crash into a lost confirmation.

## 4. A duplicate delivery still produces one email

The email worker reads the stream as consumer group `email` (pending entries first, then new ones),
checks the Notifications inbox (`notification_inbox`) and acknowledges each entry:

```
$ dart run tool/outbox.dart email-worker
note 9001 (1796047681587-0): email sent
note 9001 (1796047683281-0): already handled, skipped
Emails sent by this worker: 1

outbox 9001: sent
inbox (handled note ids): [9001]
```

The outbox row was marked sent once, and the inbox holds 9001 once. Limit: the worker sends, then
remembers; a crash between those two would send one email twice. Remembering first would instead
risk losing it, which is worse for a confirmation.

## 5. The booking-and-payment job as a saga

`dart run tool/saga.dart` runs three bookings through `SagaCoordinator`; progress goes to the
`saga_runs` and `saga_log` tables. Steps: reserve room (undo: cancel it), take deposit (undo: refund),
tell the channel manager (an outside system), confirm to the guest (outbox row).

```
saga-Aziz: Completed
saga-Bekzod: Compensated
saga-Dilnoza: NeedsAttention

saga log
  saga-Aziz | reserve room | done
  saga-Aziz | take deposit | done
  saga-Aziz | tell the channel manager | done
  saga-Aziz | confirm to the guest | done
  saga-Bekzod | reserve room | done
  saga-Bekzod | take deposit | failed: Bad state: deposit of 0 declined
  saga-Bekzod | undo reserve room | done
  saga-Dilnoza | reserve room | done
  saga-Dilnoza | take deposit | done
  saga-Dilnoza | tell the channel manager | failed: Bad state: channel manager is down
  saga-Dilnoza | undo take deposit | failed: Bad state: the card provider refused the refund for R105

in-tray (needs a person)
  saga-Dilnoza stopped at "undo take deposit": Bad state: the card provider refused the refund for R105
```

Reservations afterwards: R103 Aziz Confirmed, R104 Bekzod Cancelled (compensated), R105 Dilnoza
Confirmed with a paid deposit and a failed refund: the saga stopped and left it in the in-tray for a
person instead of guessing.

## 6. A clash reported, not resolved by a timestamp

Guest requests on a booking carry one counter per machine (`guest_requests.siblings`, a version vector
per version). `dart run tool/clash.dart`:

```
desk writes the first request                 accepted
desk and web both read it: {desk:1}
desk (offline) edits it at 10:00               accepted
web edits the version it read, at 10:01        clash
CLASH on R101: 2 versions kept
  "Late check-in, 23:00" {desk:2}
  "Baby cot, please" {web:1, desk:1}
Last-writer-wins by timestamp would keep only "Baby cot, please" (10:01) and silently delete the desk's 23:00 check-in.

a receptionist reads both and writes one answer   accepted
R101: one version
  "Late check-in 23:00 and a baby cot" {web:1, desk:3}

an old tab sends a write based on the first version   stale (refused)
```

{desk:2} and {desk:1, web:1} are concurrent: neither has seen the other, so both are kept and the
clash is reported. A write whose vector is behind the stored one is refused as stale.
