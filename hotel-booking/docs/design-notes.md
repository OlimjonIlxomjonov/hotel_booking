# PO3 desing notes
## Why desing before code
"Low level desing descides what should be in that class, what it does and who calls it"
 
 ## Where the methods live
 Cancel() and HasOverlap() in which class and why?
 Cancel() => lives in Reservation class so user can cancel it (may be?)
 HasOverlap() => lives in ReservationStore cause there are all reservations that has been done

 ## Activity traces
 Omar R8 15-15 Nov ->  False (no sharing a night) -> Reservation Confirmed -> Confirmation Email Sent! -> Accapted

# P04 design notes

## Refactoring
A refactoring changes how the code is organised (names, files, which class depends on what) but never what the app does for the guest.

Must stay the same:
- The 6 tests from Step 2 still pass after every move.
- The demo prints the same nine lines as in P03.
- The race demo still prints "Double booking!" (refactoring does not fix bugs).

Refactoring or not:
- Rename EmailSender to EmailNotificationSender: yes, every booking gives the same result.
- Move DateRange into its own file: yes, same code in a different place.
- Make BookingService accept an interface instead of a concrete class: yes, the demo prints the same nine lines.
- Fix the race so Omar gets Unavailable: no, that changes behaviour (bug fix, P09).
- Add SMS confirmations: no, that is a new feature (Step 7).

## What our code breaks
- BookingService asks for exactly ReservationStore (D: dependency inversion). In P07 we would have to edit BookingService just to use a database.
- BookingService asks for exactly EmailSender (D and O). Adding SMS means opening BookingService and changing its constructor and reserve().
- There is no way to make the email fail in a test (D), so we cannot prove that a failed email keeps the booking.
- All classes live in one file, hotel_booking.dart (S): every change touches the same file.
- The demo pause (slowStep) sits inside reserve(): noted as a smell, left on purpose for the race until P09.

## Target design
draw.io page "Classes - after": BookingService uses two interfaces, ReservationStore and NotificationSender. InMemoryReservationStore implements the store; EmailNotificationSender, SmsNotificationSender and FakeNotificationSender (tests only) implement the sender.

## Proof
- Tests: 6 passed after the refactoring (8 after Step 7: + R6 and SMS).
- Demo: the same nine lines as in P03.
- Race: still double-booked (Maya Accepted R101, Omar Accepted R102).

# P06 design notes

## Before
- Tests: 8 passed (dart test).
- Demo: the nine lines from P04 (Free rooms 12-14 Nov: R7, R8 ... Confirmation emails sent: 2).
- Race: still double-booked (Maya Accepted R101, Omar Accepted R102).

## Modules

| Module | Public contract (others may use) | Internal code (only the module, the wiring and the tests) |
|---|---|---|
| Rooms | Room, the room catalog promise (RoomCatalog) | InMemoryRoomCatalog |
| Reservations | BookingService, BookingResult, Reservation, DateRange, Guest, ReservationStatus, the store promise (ReservationStore) | InMemoryReservationStore |
| Payments | PaymentStatus, the payment service promise (PaymentService) | SimulatedPaymentService |
| Notifications | Confirmation, the notification sender promise (NotificationSender) | EmailNotificationSender, SmsNotificationSender |

In Dart a module is a folder: `lib/<module>/<module>.dart` is the contract, `lib/<module>/src/` is the internal code.

## Architecture rules
1. Reservations uses only the public contracts of other modules: BookingService may use the Notifications contract, never the email sender.
2. Rooms does not depend on any other module: it knows nothing about reservations, money or messages.
3. Payments and Notifications do not depend on Reservations: the arrows point one way, from Reservations outwards.

## Broken on purpose
Rule 1 failed: "lib/reservations/src/booking.dart imports package:hotel_booking/notifications/src/email.dart" (+10 -1). The 8 booking tests stayed green; after removing the import all 11 checks were green again.

## After
- Tests: 11 passed (8 behaviour + 3 architecture checks).
- Demo: the same nine lines as before.
- Race: still double-booked, as before.

# P07 design notes

## API decisions
- Free rooms come back sorted by room number as text, so R10 comes before R7; the `after` cursor compares text the same way.
- Clients compare the error `title` (Unavailable, InvalidDates, UnknownRoom, InvalidRequest, NotFound); `detail` is only a sentence for people and may change.
- The room type is not a fixed list in the API: it is catalog data from the rooms table, so a new type needs no API change.

## API tests
- GET /rooms/availability?checkIn=2026-11-12&checkOut=2026-11-14 → 200 with R7 and R8, next null.
- POST Maya R7 12–14 → 201 {"id":"R101",...}; then POST Omar R7 13–15 → 409 Unavailable.
- POST with checkOut equal to checkIn → 400 InvalidDates as application/problem+json.
- POST Maya, DELETE /reservations/R101 → 204; DELETE again → 404 NotFound.

## After
- Checks: 15 green (8 behaviour + 3 architecture + 4 API).
- The seven requests in docs/api-check.md gave exactly the expected answers.
- Restart check: after restarting the app R7 was still booked (R101 Cancelled, R102 Confirmed in PostgreSQL). The race still double-books (P09).

# P08 design notes

## Cache rule
Booking (POST) and cancelling (DELETE) never read the cache: they always ask PostgreSQL, the source of truth. Only the free-room search is cached.

## After
- Checks: 17 green (8 behaviour + 3 architecture + 6 API).
- 1,000 searches: 2,000 database queries without the cache, 2 with it (999 hits).
- Stale result seen before invalidation; after invalidation the search is fresh right after a booking or cancel. The race still double-books (P09).

# P09 design notes

## After
- Checks: 19 green (8 behaviour + 3 architecture + 8 API, including the two concurrency tests).
- `--race` now prints "Only one guest has R7." (the list store refuses an overlapping save).
- Race tool against one and against two instances: one 201 and one 409; exactly one Confirmed reservation for R7.
- A direct INSERT in psql is refused by `reservations_no_overlap`.

# P10 design notes

## Concurrency model
- Actor: rejected, it would also serialise bookings per room and move the booking rule out of the database (ADR-003).
- Reactive pipeline: rejected, there is only one stage.
- Fork–join: rejected, nobody waits for the email; it is not part of the booking.
- Structured concurrency: rejected, the email must outlive the request that caused it.
- Software transactional memory: rejected, there is no shared state to compose.
- Kept: a bounded queue with one worker, because the email is one fire-and-forget stage the request causes but does not own, and it needs a limit.
- What it still cannot do: survive a killed process; queued emails are lost silently (outbox fixes that).

## After
- Checks: 22 green (8 behaviour + 3 architecture + 11 API/queue).
- One booking with a 1 s mail server: 1.03 s before, 0.026 s with the queue.
- Burst of 30 with capacity 10: all 30 bookings 201, 11 accepted, 19 rejected, queued ≤ 10; drained shutdown completes all 11.

# P11 design notes

## The bug, before the fix
The test "the same key twice makes one booking and returns the same id" sends Maya's booking twice with `Idempotency-Key: k-7f3a`. On the P10 code the second answer is 409 Unavailable (Expected 201, Actual 409): Maya is told her own room is taken.

## Duplicate key
A 23505 on `idempotency_keys` now means "this request was seen before": roll back to the savepoint, read the stored hash and reservation id, and answer with them (201) or 422 if the hash differs.

## After
- Checks: 26 green (+ same key twice, reused key 422, two keys two bookings, retry helper stops at its deadline).
- Against PostgreSQL: first and retry both `201 R101`; same key with R8 → 422; two simultaneous requests with one key → both `201 R102`, one row; no key → P10 behaviour; --demo and --race unchanged; race over two instances still one 201 and one 409.

# P12 design notes

## Why the refresh said 404
The booking was committed on the primary, but the refresh read the replica, whose replay was paused, so it truthfully did not have R101 yet. Nothing was broken; the replica was behind.

## After
- Checks: 30 green (+ a booking can be read back, a guest sees her own booking while the replica is behind, someone who has not written reads the replica, her reads go back to the replica when the window ends).
- Live, replica paused: Maya with her cookie → 200 from the primary; no cookie → 404 from the replica; with the cookie 6 s later → replica again.
- Replica stopped: reads fall back to the primary, bookings carry on. sync_state is async.

# P12b design notes

## After
- Checks: 34 green (+4 coordinator tests: both commit; a refused prepare rolls back the prepared one; after a crash the log finishes both; no decision means rollback).
- Naive: R101 booked with no deposit. 2PC: a refused deposit leaves neither (R102); a good one leaves both (R103).
- Cost: 1.21 ms → 1.66 ms per booking. Crash between phases: prepared transactions hold their locks, the next guest for R7 hangs, finished by hand from coordinator-decisions.log.

# P12c design notes

## After
- Checks: 41 green (+ relay duplicate gives one email, saga completed / compensated / in-tray, version vector order, clash kept, stale refused).
- The P10 queue lost R101's confirmation on SIGKILL; with the outbox the confirmation is committed with the booking.
- Relay killed after publishing 9001: it was published twice, marked once, and the guest got one email.
- Saga: Completed (Aziz), Compensated (Bekzod, declined deposit), NeedsAttention (Dilnoza, refund refused) in the in-tray.
- Version vectors: {desk:2} vs {desk:1, web:1} reported as a clash instead of last-writer-wins.
