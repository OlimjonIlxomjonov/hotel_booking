# ADR-007: where the hotel uses two-phase commit, and where it does not

## Status
Accepted (P12b)

## Context
A booking and its deposit live in two databases (`hotel` and `payments`). Done as two local
transactions one after the other, a failure between them leaves a booking with no payment: we
produced R101 Confirmed with no deposit (docs/two-phase-commit.md).

## Decision
For the booking with its deposit, use two-phase commit with a coordinator
(`TwoPhaseCoordinator`, lib/two_phase.dart):
1. every participant does its work and runs `PREPARE TRANSACTION '<id>-<participant>'`;
2. if all said yes, the coordinator flushes `<id> commit` to its decision log, otherwise `<id> abort`;
3. it sends `COMMIT PREPARED` (or `ROLLBACK PREPARED`) to each participant;
4. after a crash, `recover` reads the log: commit finishes with COMMIT PREPARED, no decision means abort.

PostgreSQL needs `max_prepared_transactions > 0` on the primary and the replica (docker-compose.yml).

We use it only where both resources are databases we run, on a fast local network, for one short
step (insert a booking and its deposit).

We do not use it:
- for anything that calls an outside service (card provider, email, SMS): they cannot PREPARE;
- across services owned by different teams, or over slow links;
- for long work: while prepared, the rows stay locked.
For those, P12c's outbox and saga keep each step local and undo with compensation.

## Consequences
+ No half-finished state: a refused deposit rolled the booking back too (R102: neither).
+ The extra cost was small here: 1.66 ms instead of 1.21 ms per booking.
- The blocking window: if the coordinator dies after prepare, the prepared transactions keep their
  locks with no session behind them. Another guest booking R7 for the same night hung (5 s in psql,
  8 s through the API) until we finished them by hand from the decision log.
- Somebody (or a recovery job) must watch `pg_prepared_xacts` and the decision log; an abandoned
  prepared transaction also holds back VACUUM.
- The coordinator's log is now as important as the data: lose it, and nobody knows whether a prepared
  pair should commit or roll back.

## Rejected
- Two local commits one after the other: cheapest, and leaves bookings with no payment.
- Writing the payment first, then the booking: the opposite half-finished state (money taken, no room).
- Doing nothing about crashes and relying on `statement_timeout`: the timeout cancels the waiting
  guest, not the prepared transaction; the lock stays.
