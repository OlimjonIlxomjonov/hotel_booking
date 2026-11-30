# Both or neither across two databases

The booking lives in the `hotel` database and its deposit in a second database, `payments`
(db/payments.sql). Measured on our laptop with PostgreSQL 15 (`max_prepared_transactions = 10`),
both databases on one server; the coordinator is `TwoPhaseCoordinator` in lib/two_phase.dart and the
runs are `dart run tool/two_phase.dart <mode>` with `HOTEL_DB_PORT=5434`.

## 1. The naive way: a booking with no payment

Commit the booking on `hotel`, then insert the deposit on `payments` in a second, separate
transaction. The deposit is refused (amount 0 breaks `CHECK (amount_cents > 0)`):

```
$ dart run tool/two_phase.dart naive
The payment failed after the booking committed: new row for relation "deposits" violates check constraint "deposits_amount_cents_check"
R101: booking Confirmed, no deposit
```

| # | hotel database | payments database |
|---|---|---|
| 1 | BEGIN; INSERT R101; COMMIT | |
| 2 | R101 is Confirmed and visible | BEGIN; INSERT deposit R101, 0 → CHECK fails; ROLLBACK |
| 3 | R101 stays Confirmed | no deposit |

The half-finished state: the room is taken and nothing was paid. A crash between the two commits
leaves exactly the same state.

## 2. Two-phase commit: both or neither

The coordinator asks every participant to do its work and `PREPARE TRANSACTION`; only if all of them
said yes does it write `commit` to its decision log (coordinator-decisions.log, flushed to disk), and
then sends `COMMIT PREPARED` to each. If any prepare fails it writes `abort` and sends
`ROLLBACK PREPARED` to those that prepared.

```
$ dart run tool/two_phase.dart 2pc-fail
Committed: false
R102: no booking, no deposit
Decision log: booking-R102 abort

$ dart run tool/two_phase.dart 2pc
Committed: true
R103: booking Confirmed, deposit 3000 Paid
```

Each participant uses its own transaction id, `booking-R103-bookings` and `booking-R103-payments`:
prepared transaction ids must be unique in the whole PostgreSQL server, and our two databases share one.

## 3. What the extra round trip costs

`dart run tool/two_phase.dart measure 200`, connections opened once and reused:

```
200 bookings with a deposit each
Two local commits, one after another: 1.21 ms per booking
Two-phase commit (prepare, log, commit): 1.66 ms per booking
```

About 0.45 ms more per booking on one laptop: a second message to each database plus the flushed
decision log. Between two machines every booking also pays an extra network round trip per participant.

## 4. The coordinator dies between the two phases

`dart run tool/two_phase.dart crash` prepares both databases, writes `booking-R505 commit` to the
log, and is then killed with SIGKILL before it sends COMMIT PREPARED (exit code 137).

```
 gid                   | database | prepared
-----------------------+----------+-------------------------------
 booking-R505-bookings | hotel    | 2026-11-30 19:01:42.667398+05
 booking-R505-payments | payments | 2026-11-30 19:01:42.692334+05
```

The prepared transactions have no session any more (`pid IS NULL` in pg_locks), and they still hold
their locks:

```
    db    |   locktype    |   relation   |       mode
----------+---------------+--------------+------------------
 hotel    | relation      | reservations | RowExclusiveLock
 payments | relation      | deposits     | RowExclusiveLock
          | transactionid |              | ExclusiveLock     (one per prepared transaction)
```

Another guest books R7 for the same night. The exclusion constraint has to wait for the prepared row
to be committed or rolled back, so the request hangs, and nothing releases it:

```
psql with statement_timeout = 5s:  ERROR:  canceling statement due to statement timeout   (5002 ms)
POST /reservations through the app: 000 in 8.00 s  (curl gave up)
```

Recovery by hand: read the coordinator's decision log, then finish both prepared transactions the
same way.

```
$ tail -1 coordinator-decisions.log
booking-R505 commit
COMMIT PREPARED 'booking-R505-bookings';   -- on hotel
COMMIT PREPARED 'booking-R505-payments';   -- on payments
0 prepared left
```

Now Omar's booking for R7 on 24 December answers `409 Unavailable`, and R505 has its booking and
its 3000 deposit. If the log had no decision for the id, the rule is presumed abort:
`ROLLBACK PREPARED` on both (`TwoPhaseCoordinator.recover` does exactly this, tested).
