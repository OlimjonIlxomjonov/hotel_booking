# The confirmation email, taken out of the request

All runs: the app started with `HOTEL_EMAIL_SECONDS=1` (the simulated mail server takes one second),
then `dart run tool/burst.dart` (30 legal bookings, R7 and R8, one night each, 1–15 December).

## What the email was costing the guest

The email sent inside the request:

```
one booking: 201 in 1.03 s

Sending 30 bookings, one after another...

Accepted: 30
Rejected: 0
Slowest booking: 1062 ms
Total: 30.5 s
```

Thirty seconds to do about thirty milliseconds of work. Every guest waited a full second for a room
that was already theirs.

## With a queue in front of the sender

The same one-second sender, wrapped in `QueuedNotificationSender`:

```
one booking: 201 in 0.026 s
{"notificationsAccepted":1,"notificationsRejected":0,"notificationsCompleted":0,"notificationsQueued":0}
```

The booking answers in about 26 ms over HTTP; the email is sent later by the worker.

## Why an unbounded queue is not the answer

`HOTEL_QUEUE_CAPACITY=10000`:

```
Accepted: 30
Rejected: 0
Slowest booking: 67 ms
Total: 0.1 s

GET /stats
{"notificationsAccepted":30,"notificationsRejected":0,"notificationsCompleted":0,"notificationsQueued":29}
```

Every guest was answered at once, and 29 emails are sitting in memory waiting for a worker that sends
one a second. Nothing refused them. With a burst of thirty thousand the queue would grow until the
process ran out of memory and took the bookings down with the emails.

## With a bound, and counted rejections

Default capacity 10, one worker:

```
Accepted: 30
Rejected: 0
Slowest booking: 68 ms
Total: 0.1 s

GET /stats
{"notificationsAccepted":11,"notificationsRejected":19,"notificationsCompleted":0,"notificationsQueued":10}
```

Eleven seconds later:

```
{"notificationsAccepted":11,"notificationsRejected":19,"notificationsCompleted":11,"notificationsQueued":0}
```

All 30 bookings succeeded; 19 confirmations were refused on purpose because the queue was full;
queued never went above 10; accepted 11 = completed 11 + queued 0.

If `notificationsRejected` is above zero in normal running, the bound, the worker count or the
sender is wrong, and `notificationsQueued` tells us which.

## What stopping the app does

Burst, wait 3 s, then Ctrl+C (SIGINT). Before stopping: accepted 11, completed 3, queued 7.

With the drain:

```
Draining the notification queue...
Notification worker stopped. accepted=11 completed=11 queued=0
```

Nobody was owed an email.

Without the drain (`close(drain: false)`):

```
Notification worker stopped. accepted=11 completed=4 queued=7
```

accepted == completed + queued still holds (11 = 4 + 7): nothing is lost yet. The seven are lost a
moment later when the process exits, and no counter or log line records it.

## What this design still loses

The queue lives in memory. Ctrl+C and a normal deploy drain it, but `kill -9`, a crashed container
or a power cut loses every queued confirmation, silently. The honest fix is to write the job into
the database in the same transaction as the booking, so both are saved or lost together: the
transactional outbox (P17; we build an outbox in P12c).
