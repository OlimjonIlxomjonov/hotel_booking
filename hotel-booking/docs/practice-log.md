# Practice log

What each practice changed in this project.

## P03 · Hotel booking domain and UML workshop
- First version of the app: search free rooms, book, refuse clashes, cancel, view, and the race demo.
- docs/requirements.md (R1–R5), docs/design-notes.md (P03), docs/diagrams.drawio (use cases, class, sequence, activity).

## P04 · Refactor a reservation design
- Step 2: 6 characterization tests in test/booking_service_test.dart; the P03 file moved to lib/ so tests can import it.
- Step 5: the one big file split into lib/domain.dart, lib/notifications.dart, lib/stores.dart, lib/booking.dart; lib/hotel_booking.dart only exports them; bin/main.dart is the only place that picks the real store and sender.
- Interfaces: `ReservationStore` (implemented by `InMemoryReservationStore`) and `NotificationSender` (implemented by `EmailNotificationSender`). BookingService depends only on the interfaces (D of SOLID).
- Step 7: `FakeNotificationSender` in the tests, new rule R6 (a failed confirmation keeps the booking, `BookingResult.notificationFailed`), `SmsNotificationSender` added without editing BookingService (O of SOLID). 8 tests green.
- Docs: R6 in requirements.md; design-notes.md P04 sections (Refactoring, What our code breaks, Target design, Proof); draw.io page "Classes - after".
- Proof: demo prints the same nine lines, race still double-books.

## P05 · Hotel domain and context boundaries
- No code changes (still 8 green tests).
- docs/quality-scenarios.md: stakeholders and six quality scenarios S1–S6 (performance, data integrity, availability, security, modifiability, sustainability), each with seven lines and a measured result.
- docs/contexts.md: 18 hotel words with meanings and code names; four bounded contexts (Rooms, Reservations, Payments, Notifications) with job, words, rules, needs and tells; "Same word, different meaning" (Room, Status, Cancel); owners of the 8 rule cards; what crosses each border (ReservationConfirmed event, rooms question, deposit question).
- draw.io page "Context map": 4 contexts, Reservations green, 2 question arrows and 1 dotted event arrow, all starting at Reservations.

## P06 · Modular-monolith architecture review
- The P04 code moved into four modules under lib/: `rooms/`, `reservations/`, `payments/`, `notifications/`. Each has a public contract file (`<module>.dart`) and internal code in `src/`.
- Rooms: `Room` and the new `RoomCatalog` promise with `InMemoryRoomCatalog`.
- Notifications: its own `Confirmation` message (reservationId, guestEmail, roomNumber, checkIn, checkOut) so it no longer needs the Reservation class; email and SMS senders are internal.
- Reservations: domain types, the store promise, BookingService (now sends a Confirmation), internal `InMemoryReservationStore`.
- Payments (new): `PaymentStatus`, `PaymentService.takeDeposit`, internal `SimulatedPaymentService` (used later in P12c/P17).
- bin/main.dart is the only app file that imports `src/` code (the wiring); the room list comes from the catalog.
- test/architecture_test.dart: 3 border checks that read import lines (Reservations uses only contracts; Rooms depends on nothing; Payments/Notifications never depend on Reservations). Broke rule 1 on purpose, saw it fail, undid it. 11 green.
- Docs: design-notes.md P06 sections (Before, Modules, Architecture rules, Broken on purpose, After); adr-001-modular-monolith.md; draw.io page "Modules".

## P07 · Capacity and API design studio
- docs/ moved into the hotel-booking/ folder (the course layout: the API serves docs/openapi.yaml and curl reads docs/requests/ from there).
- docs/capacity.md: five assumptions and five results (0.33 searches/s average, 3.33/s = 200/min peak, 133 DB queries/s, 4.38 MB/year, bandwidth) and what P08 measures.
- docker-compose.yml (PostgreSQL 18) and db/init.sql (rooms and reservations tables, R7 and R8). Locally we ran the same init.sql on Homebrew PostgreSQL 15 because Docker is not installed.
- docs/openapi.yaml: the API contract (GET /rooms/availability with limit/after, POST /reservations, DELETE /reservations/{id}, five error titles as RFC 9457 problem details).
- lib/api.dart (shelf + shelf_router): three endpoints outside the four modules, plus GET /openapi.yaml; a UnitOfWork runs each request's work and saves at the end.
- bin/main.dart: no argument starts the web app on http://localhost:5080; --demo and --race keep the old output.
- PostgreSQL stores (package postgres): `PostgresRoomCatalog` (rooms internal), `PostgresReservationStore` with `saveChanges()` (reservations internal). The store promise and BookingService became async (FutureOr + await); RoomCatalog.all() returns FutureOr.
- test/api_test.dart: 4 API tests through the shelf handler. 15 green.
- docs/requests/*.json, docs/api-check.md (seven requests ✓ + restart check), design-notes.md P07 sections (API decisions, API tests, After).

## P08 · Cache and scale experiment
- `Stats` (searches, databaseQueries, cacheHits, cacheMisses) and `CountingReservationStore` in lib/api.dart; new endpoint GET /stats; openapi.yaml version 1.1.0 with /stats and the Stats schema.
- tool/measure.dart: sends 1,000 searches and prints average, p95, total and the GET /stats difference.
- docker-compose.yml: Redis 8 `cache` service (locally: Homebrew redis-server).
- lib/api_cache.dart: `KeyValueStore` (GET/SET EX/INCR), `RedisKeyValueStore` (package redis), `AvailabilityCache` with key availability:v{version}:{checkIn}:{checkOut}, TTL 30 s.
- Search endpoint does cache-aside (Redis first, PostgreSQL on a miss). Successful POST and DELETE call `cache.invalidate()` (INCR availability:version). Booking never reads the cache.
- Tests: in-memory KeyValueStore in the API tests, +2 cache tests ("second search is answered by the cache", "a booking and a cancel make the next search fresh"). 17 green.
- Measured: no cache 2,000 queries / p95 1.3 ms; cache 2 queries, 999 hits / p95 0.9 ms. Reproduced the stale result (R7 still listed after booking, Omar still gets 409), fixed with invalidation; hot-key notes for New Year.
- Docs: cache-experiment.md, adr-002-cache-availability.md, design-notes.md P08 (Cache rule, After).

## P09 · Protect the last seat
- Reproduced the double booking with tool/race_http.dart (two POSTs at the same moment) against one and against two app instances; HOTEL_SLOW_STEP and HOTEL_PORT added to the wiring.
- Reservation ids now come from a PostgreSQL sequence `reservation_ids` via `nextReservationId()` in the store contract (the list store counts rows).
- docs/interleaving.md: the 8-step trace, the anomaly (write skew), and the four repairs with measured costs: in-process lock (works only with one instance), SELECT ... FOR UPDATE on a guard row (loser waited 0.90 s), optimistic version check (nobody waited, loser retried), exclusion constraint.
- Kept: `reservations_no_overlap` EXCLUDE USING gist constraint (btree_gist) in db/init.sql. Turning it on failed over the duplicate rows until one was cancelled. A direct psql INSERT is refused.
- Code: `OverlapRejected`; PostgresReservationStore maps SQLSTATE 23P01 to it; BookingService answers Unavailable; the list store's save refuses overlaps too, so `--race` now says "Only one guest has R7."
- Tests: +2 concurrency tests (two bookings at the same moment give one reservation; store refuses an overlapping save without the pre-check). 19 green.
- docs/adr-003-booking-concurrency.md.

## P10 · Bounded async processing
- `EmailNotificationSender(sendSeconds:)` (HOTEL_EMAIL_SECONDS) makes the simulated mail server slow; measured 1.03 s per booking and 30.5 s for 30 bookings with the email inside the request.
- lib/notifications/src/queued.dart: `QueuedNotificationSender`, a bounded in-memory queue (HOTEL_QUEUE_CAPACITY, default 10) with background workers (HOTEL_WORKERS, default 1). A full queue refuses and counts instead of waiting; `close(drain:)` empties it on shutdown.
- Notifications contract: `sendConfirmation` returns FutureOr (BookingService awaits it), `NotificationCounts` and `CountingNotificationSender` so the API reads the counters without importing internal code.
- GET /stats also shows notificationsAccepted/Rejected/Completed/Queued (openapi.yaml 1.2.0). bin/main.dart wires the queue and drains it on SIGINT.
- tool/burst.dart: 30 legal bookings then GET /stats. Measured: queue → 26 ms per booking; unbounded → 29 jobs in memory; bounded → 11 accepted, 19 rejected, all 30 bookings succeed; drain vs no drain on shutdown.
- Tests: +3 queue tests (booking does not wait, burst refused and counted, drained shutdown finishes all). 22 green.
- Docs: queue-trace.md, adr-004-notification-concurrency.md, design-notes.md P10 (six concurrency shapes, After).

## P11 · Request failure and safe retry
- Step 1 test first: same `Idempotency-Key` twice. On the P10 code it failed (second answer 409 for Maya's own room).
- db/init.sql: `idempotency_keys` table (key PRIMARY KEY, request_hash, reservation_id, created_at).
- Reservations module: `IdempotencyStore` contract with `KeyClaim` (claim, complete, release), `InMemoryIdempotencyStore` for tests, `PostgresIdempotencyStore` (INSERT in a savepoint, catches exactly 23505 and reads the stored row).
- bin/main.dart: the unit of work is now one transaction (`pool.runTx`) for the key and the booking; a non-2xx answer rolls back. Every handler returns its Response to the unit of work.
- POST /reservations: without the header it behaves as before; with it: new key → book and complete (or release on 409); same key + same md5 request hash → the first 201 again; same key + different hash → 422 IdempotencyKeyReused. openapi.yaml 1.3.0.
- PostgresReservationStore: SAVEPOINT around the INSERT so a refused insert does not poison the transaction; a deadlock (40P01) is retried once.
- lib/api_retry.dart: `withBackoff` with exponential backoff (100 ms doubling to 3200 ms), full jitter and a deadline measured on a monotonic clock.
- Tests: +4 (same key twice, reused key 422, two keys two bookings, retry helper stops at deadline). 26 green. Package crypto added for md5.
- docs/adr-005-idempotent-booking.md.

## P12 · Read replica and read-your-writes
- docker-compose.yml: a `replica` service (pg_basebackup -R -X stream -S replica, port 5433); db reads db/pg_hba.conf (new, allows replication) and keeps at most 1 GB of WAL for the slot; db/init.sql creates the replication slot. Locally verified with two PostgreSQL 15 servers (primary 5434, replica 5433): streaming, read-only replica.
- docs/replica-lag.md: lag quiet (0 bytes) and after 200 000-row bursts (105–147 ms); bytes_behind is the honest number right after a burst.
- New endpoint GET /reservations/{id} (the guest's booking page) using `BookingService.findReservation`. openapi.yaml 1.4.0 (operation, Hotel-Read-From header, Set-Cookie on 201/204, ReservationDetails schema).
- lib/api_reads.dart: `ReadFrom`, `ReadAnswer`, `ReadWork`, and `ReadYourWrites` (cookie `hotel-wrote-at`, 5 s window, injected clock). Reads (booking page, search cache miss) go to the replica unless the client wrote in the last 5 s; every read answers `Hotel-Read-From`.
- bin/main.dart: a second pool to the replica (HOTEL_REPLICA_PORT), `reads()` falls back to the primary when the replica does not answer.
- Reproduced the empty refresh (paused replay → 404 from the replica), fixed with the cookie. Experiments: replica stopped (reads fall back, bookings fine); synchronous remote_apply with the replica stopped (booking hangs on SyncRep, saved without the guest being told); commit timings per mode.
- Tests: +4 (30 green). docs/adr-006-read-replica.md.

## P12b · Both or neither across two databases (two-phase commit)
- Detailed course pages were not published yet (only the planning brief); built from the brief.
- db/payments.sql: a second database `payments` with a `deposits` table; docker-compose.yml mounts it and sets `max_prepared_transactions=10` on db and replica.
- lib/payments/src/postgres_deposits.dart: `PostgresDepositStore` (Payments' own SQL).
- lib/two_phase.dart: `TwoPhaseCoordinator` (prepare all → flush decision to the log → commit all; abort on any refused prepare; `recover` from the log, presumed abort), `Participant`, `DecisionLog`/`FileDecisionLog`, and `PostgresParticipant` (BEGIN, work, PREPARE TRANSACTION, COMMIT/ROLLBACK PREPARED; gid suffixed with the participant name).
- tool/two_phase.dart: `naive` (booking with no payment), `2pc-fail` (neither), `2pc` (both), `measure` (1.21 vs 1.66 ms), `crash` (SIGKILL after the decision).
- Showed the blocking window: locks held by the abandoned prepared transactions, another booking hanging, manual COMMIT PREPARED from the decision log.
- Tests: +4 coordinator tests with fake participants. 34 green.
- Docs: two-phase-commit.md, adr-007-two-phase-commit.md, design-notes.md P12b.

## P12c · An outbox, a saga, and a clash you can see
- Detailed course pages were not published yet (only the planning brief); built from the brief.
- Reproduced a lost confirmation: P10's in-memory queue, process killed after booking R101 (tool/outbox.dart lost).
- Outbox: `outbox` table (ids from 9001); `OutboxNotificationSender` (Reservations) writes the confirmation in the booking's transaction; the app's unit of work now uses it instead of the in-memory queue.
- Broker: Redis stream on port 6380 (`broker` service in docker-compose.yml); lib/broker.dart (`RedisStreamBroker`, consumer group read + XACK).
- Relay: lib/outbox_relay.dart publishes each unsent row, then marks it sent. Killed between the two: note 9001 published twice, marked once.
- Email worker with an inbox (lib/notifications/src/inbox.dart, `notification_inbox` table): the duplicate is skipped, one email sent.
- Saga: lib/saga.dart (`SagaCoordinator`, `PostgresSagaLog` → `saga_runs`, `saga_log`); tool/saga.dart runs reserve room → take deposit → channel manager → confirm. Completed, Compensated (declined deposit cancels the room), NeedsAttention (refund refused) shown in the in-tray. PaymentService gained `refund`.
- Version vectors: lib/version_vector.dart (`VersionVector`, `applyWrite`); `guest_requests` table; tool/clash.dart shows a concurrent edit reported as a clash, then resolved by a person; a stale write refused.
- Tests: +7 (41 green). Docs: outbox-saga-clash.md, adr-008-sagas-and-local-transactions.md, design-notes.md P12c.
