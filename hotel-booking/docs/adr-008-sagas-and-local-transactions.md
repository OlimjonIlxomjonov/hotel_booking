# ADR-008: which hotel jobs are sagas, and which stay inside one database

## Status
Accepted (P12c). Replaces the in-memory confirmation queue of ADR-004 on the booking side.

## Context
P10's in-memory queue lost a confirmation when the process was killed (R101 booked, no email, nothing
recorded). A booking with a deposit and an outside channel manager spans systems we do not control,
where two-phase commit (ADR-007) is not available. Two machines (the front desk and the website) can
edit the same guest request while apart.

## Decision
Stay inside one database transaction (no saga):
- booking a room and writing its confirmation into the `outbox` table;
- the booking rule (ADR-003) and the idempotency key (ADR-005);
- cancelling a reservation.

Outbox and relay for every message that leaves the database:
- the relay publishes each unsent row to the broker (Redis stream) and only then marks it sent;
- consumers keep an inbox of handled note ids, so a duplicate delivery is skipped.

Saga with compensations, progress in `saga_runs`/`saga_log`:
- booking with a deposit and the channel manager: reserve room (undo cancel), take deposit (undo
  refund), tell the channel manager, confirm to the guest;
- a compensation that fails stops the saga as `NeedsAttention`: the in-tray for a person.

Version vectors for data edited on more than one machine (guest requests): concurrent versions are
kept and reported as a clash; a stale write is refused; no timestamp decides.

## Consequences
+ A confirmation can no longer be lost by a crash: it is committed with the booking and relayed until
  marked; duplicates are absorbed by the inbox (9001 delivered twice, one email).
+ A declined deposit undoes the room hold automatically (Bekzod).
- Messages are at least once: every consumer must be idempotent.
- A saga is not isolated: between steps other guests can see a held room that may still be cancelled.
- A failed refund needs a person (Dilnoza is in the in-tray), so someone must watch it.
- Clashes need a person or a merge rule; the version vectors grow with the number of machines.
- One more running program: the broker, and the relay and email worker as processes.

## Rejected
- Keeping the in-memory queue: loses messages on kill (shown).
- Marking the outbox row before publishing: a crash loses the message.
- Two-phase commit with the card provider and channel manager: they cannot prepare.
- Last-writer-wins by timestamp for guest requests: silently deleted the desk's edit in our run.
