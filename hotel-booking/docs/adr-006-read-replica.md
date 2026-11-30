# ADR-006: reads that may be a moment old go to a replica

## Status
Accepted (P12)

## Context
Every read and every write went to one PostgreSQL. Reads far outnumber writes: every booking is
preceded by searches and every booking page is refreshed. A replica that copies the primary can take
the reads, but it copies a moment later. We measured 0 bytes behind when quiet and 105–147 ms until
the replica had the last row of a 200 000-row burst (docs/replica-lag.md). A guest who books and
refreshes inside that moment is told her booking does not exist: with replay paused we got
`404 ... Hotel-Read-From: replica` for R101 right after its 201.

## Decision
Writes, and every read inside a write, go to the primary: the pre-check, the idempotency key and the
INSERT all run in the booking's transaction there.

Reads that may be a moment old go to the replica:
- `GET /rooms/availability` on a cache miss;
- `GET /reservations/{id}` (new: the guest's booking page).

Except for a guest who has just written: a booking (201) or a cancel (204) sets the cookie
`hotel-wrote-at`; for 5 seconds (`HOTEL_READ_YOUR_WRITES_SECONDS`) that client's reads go to the
primary. 5 s is about thirty times the worst lag we measured.

If the replica is stopped, restarting or refusing connections, the read is asked again on the
primary. Every read answers with `Hotel-Read-From: primary` or `replica`.

The primary does not wait for the replica before it confirms a booking (asynchronous replication).

## Consequences
- The replica takes every read except those of guests who wrote in the last five seconds. A guest
  always sees her own booking and cancel on the device she made them from.
- Others may see the hotel up to the replica's lag behind. A search that misses the cache right after
  a booking can read the replica before it has the booking and put that answer in Redis for 30 s; a
  guest who acts on it gets 409 from the primary's exclusion constraint, so the room is never sold
  twice, she is just told late. The guest who booked can get that cached search too; her booking page
  is never cached, so it is always right.
- The promise belongs to the device: Maya on her laptop has no cookie and reads the replica.
- Five seconds is a bet: a replica further behind than that (long burst, restart) breaks the promise.
- A replica that accepts the connection and then never answers is not detected; reads wait. A timeout
  would limit that; P12 does not add one.
- If the primary is lost, bookings the replica had not received yet are lost with it. A read replica
  does not protect bookings.

## Rejected
- Every read on the primary: correct, and the replica does nothing.
- Waiting for the replica before confirming (`synchronous_commit = remote_apply`): no read is ever
  stale, but every booking waits for a second machine, and while the replica is down no booking is
  confirmed; Ali's booking waited with no answer (curl gave up after 10 s) and was saved anyway.
- Remembering the guest's last write position (LSN) and using the replica only once it has replayed
  that far: precise with no window to guess, but it needs a query to the replica on every read and
  the position carried in the cookie.
