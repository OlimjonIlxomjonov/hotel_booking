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
