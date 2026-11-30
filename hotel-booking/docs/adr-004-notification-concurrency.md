# ADR-004: Send confirmation emails from a bounded queue

- Status: accepted
- Date: 2026-11-14
- Supersedes: nothing. Extends ADR-003 (the booking rule in the database).

## Context

Sending the confirmation email inside the booking request made a booking of a few milliseconds take
1.03 s, and 30 bookings took 30.5 s (`docs/queue-trace.md`). The room is already the guest's when the
reservation commits; the email only tells them what the 201 already said.

An unbounded queue trades the slow request for unbounded memory: a burst of 30 left 29 jobs in
memory, and a burst of 30,000 would leave 30,000 until the process died, taking the bookings with it.

## Decision

Send confirmations from a **bounded in-memory queue** drained by a background worker.

- The queue holds 10 jobs (`HOTEL_QUEUE_CAPACITY`) and there is 1 worker (`HOTEL_WORKERS`).
- When the queue is full a job is **refused and counted**, not waited for. The booking still succeeds.
- Four counters on `GET /stats`: accepted, rejected, completed, queued; `accepted = completed + queued`
  once nothing is in flight.
- Stopping the app (SIGINT) drains the queue before the worker stops.

## Alternatives considered

- **No queue (send inside the request):** every guest waits for the mail server, and a mail outage
  becomes a booking outage.
- **Unbounded queue:** no answer to a consumer slower than the producer; the limit becomes the machine.
- **Actor per room:** would serialise bookings per room and move the booking rule out of the database,
  which ADR-003 decided against.
- **Reactive pipeline:** built for many stages with backpressure; we have one stage.
- **Fork–join:** splits work the request waits for; nobody waits for this email.
- **Structured concurrency:** for work the request owns and that must not outlive it; this email must
  outlive the request.
- **Software transactional memory:** composes shared in-memory state; there is no shared state here
  except the queue.

## Consequences

- A booking answers in about 26 ms over HTTP and no longer depends on the mail server.
- Under a burst some guests get a room and no email (19 of 30 in our burst). That is now a counted,
  visible number, `notificationsRejected`.
- The queue is in memory: a clean shutdown drains it, `kill -9` loses it and nothing records what was lost.
- The booking and the confirmation succeed and fail independently.

## When to revisit

- When a lost confirmation stops being acceptable: the transactional outbox (P12c, P17).
- When `notificationsRejected` is regularly above zero.
- When a second kind of background job appears.
