# ADR-005: a booking can be retried safely

## Status
Accepted (P11)

## Context
A client that does not receive a reply cannot tell whether its booking was made: the request may
have been lost, the server may have crashed before COMMIT, or the booking committed and only the
reply was lost. Only the last case leaves a reservation, and nothing the client can see says which
one happened. Retrying blindly is right twice and wrong once: in the last case P09's exclusion
constraint refuses the retry with 409, because the room is already booked, by the same guest. Our
Step 1 test showed exactly that on the P10 code (Expected 201, Actual 409).

## Decision
A client may send an `Idempotency-Key` header with `POST /reservations`. The client makes the key
once, when the guest taps Book, and sends it unchanged on every attempt.

The server claims the key and makes the booking in ONE transaction (`pool.runTx` in bin/main.dart):
insert the key with an md5 hash of `guestName|guestEmail|room|checkIn|checkOut`, book, write the
reservation id next to the key, commit. A non-2xx answer rolls the transaction back. The key is the
primary key of `idempotency_keys`, so a repeat collides there (SQLSTATE 23505, caught exactly, inside
a savepoint).

On a collision the server compares the stored hash:
- the same hash: answer 201 with the reservation it already made, and book nothing;
- a different hash: answer 422 `IdempotencyKeyReused`.

Two requests with the same key at the same moment cannot both book: the second INSERT waits for the
first transaction, then finds the key. We sent two at once and both got R102, with one row.

A refused booking (409) releases its key, so a later attempt can try again.

Clients retry with exponential backoff from 100 ms, doubling to 3200 ms, with full jitter, and stop
at the caller's deadline (`withBackoff` in lib/api_retry.dart). Only retry what might succeed next
time (timeouts, connection failures, 503), never 400 or 422.

## Consequences
A retry after a lost reply gets the booking the first attempt made; the guest is never told her
own room is taken.

It costs a table, a row per booking attempt and a cleanup job: keys are kept 24 hours, longer than
any client retries. Deleting keys too early turns a retry back into a new booking.

Each request now holds one pooled connection for its whole transaction, so requests to one instance
take turns.

The repeat answers with the stored reservation id and "Confirmed"; if the booking was cancelled in
between it still says Confirmed. GET/DELETE are how a client learns the current state.

The guarantee covers one database only. A future call to a payment provider is outside the
transaction and needs its own record before and after the call.

It does not replace the exclusion constraint: that stops two bookings of one room for the same
nights; this makes a repeated request get the first answer. Both are needed.

## Rejected
- Checking whether a matching booking already exists before booking: the check travels over the
  same network that just failed, and "a booking like this" is not well defined when a guest may
  really want two.
- Writing and committing the key first, then booking: a crash in between leaves a key that points
  at a booking that was never made.
- Making the client ask before retrying: it has nobody to ask, which is the situation we started from.
- Retrying a fixed number of times with no jitter: clients that failed together come back together.
