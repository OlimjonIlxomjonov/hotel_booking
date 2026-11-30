# ADR-003: Protect the booking rule in the database

- Status: accepted
- Date: 2026-11-09
- Supersedes: nothing. Extends ADR-001 (the modular monolith) and ADR-002 (the cache).

## Context

The booking rule is: a room never has two Confirmed reservations covering the same night.
Until now it lived only in `BookingService.reserve`, which checks for an overlap and then
saves. Two requests at the same moment both read "no clash", both insert, both commit, and
the room is double-booked. `tool/race_http.dart` reproduces it on every run, with one
instance and with two, and `docs/interleaving.md` has the statement-by-statement trace.
The anomaly is write skew, so Repeatable Read does not stop it, and `SELECT ... FOR UPDATE`
on the reservations does not either: at check time there is no overlapping row to lock.

## Decision

Enforce the rule in PostgreSQL with an exclusion constraint:

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

ALTER TABLE reservations
  ADD CONSTRAINT reservations_no_overlap
  EXCLUDE USING gist (
    room WITH =,
    daterange(check_in, check_out, '[)') WITH &&
  ) WHERE (status = 'Confirmed');
```

Keep the pre-check in `BookingService.reserve`. The PostgreSQL store turns SQLSTATE 23P01 on
`reservations_no_overlap` into `OverlapRejected`, and BookingService answers `Unavailable`,
so the guest gets the same readable `409`. Reservation ids come from the sequence
`reservation_ids`, so two requests never both get R101.

## Alternatives considered

**An in-process lock.** Correct with one instance and worthless with two: we started a
second instance on port 5081 and the double booking came back. Rejected because
docs/capacity.md assumes we can add instances.

**`SELECT ... FOR UPDATE` on a guard row.** Correct, but the loser waited 0.90 s for a room it
was never going to get, every booking for a room queues behind the one in front, and a guard
row must exist for every room forever.

**Optimistic version checking.** Correct and nobody waited, but the loser did its work twice,
every write path needs retry code with a limit, and the rule is still only kept by code that
remembers to use it.

**Serializable isolation.** Correct with no schema change, but every transaction would have to
handle serialization failures and retry: a larger change than this one rule needs.

## Consequences

- The rule now holds for every code path that writes a reservation, including psql: a direct
  INSERT was refused with "conflicting key value violates exclusion constraint".
- A booking can fail with a constraint violation that the app must map to 409; two new tests
  cover the race and the store refusing an overlapping save.
- The constraint only covers a rule inside the `reservations` table.
- Each write also maintains a GiST index; at our capacity this does not matter.
- `db/init.sql` and the running database both had to change.
- The constraint would not switch on while R7 had two overlapping Confirmed reservations;
  we had to cancel R106 first.

## When to revisit

- A second rule that does not fit in one table.
- Bookings frequent enough for the GiST index writes to show up in a measurement.
- Reservations written by more than one service.
