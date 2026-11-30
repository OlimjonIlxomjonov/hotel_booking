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
