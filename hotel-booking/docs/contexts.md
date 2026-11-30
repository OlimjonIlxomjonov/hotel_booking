# Hotel contexts

## Words

| Word | Meaning here | Name in our code |
|---|---|---|
| Stay | Check-in to check-out, half-open: 12–14 Nov = the nights of the 12th and 13th | DateRange (checkIn, checkOut) |
| Reservation | Guest + room + stay + status, with an id such as R101 | Reservation |
| Confirmed | The room is promised to this guest for these nights | ReservationStatus.confirmed |
| Guest | The person who books, with a name and an email (Maya) | Guest |
| Room | A room the hotel sells, with a number and a type (R7 Standard) | Room (number, type) |
| Room type | The kind of room: Standard or Deluxe | Room.type |
| Nightly price | What one night in a room of this type costs (Deluxe costs more) | not in code yet |
| Out of service | A room that cannot be sold for a while, for example during repairs | not in code yet |
| Cancelled | The promise is withdrawn; the nights are free again | ReservationStatus.cancelled |
| Book | Ask for a room for a stay; the answer is Accepted, Unavailable or InvalidDates | BookingService.reserve(guest, room, stay) |
| Cancel | Withdraw a reservation by its id (Maya cancels R101) | BookingService.cancel(reservationId) |
| Free rooms | The rooms with no Confirmed reservation that shares a night of the stay | BookingService.findFreeRooms(stay) |
| Deposit | 30% of the stay's price, taken when the guest books | not in code yet |
| Paid | The deposit was taken successfully | not in code yet |
| Declined | The deposit could not be taken | not in code yet |
| Confirmation message | The email or SMS that tells the guest the booking is confirmed | NotificationSender.sendConfirmation(reservation) |
| Sent | The message reached the provider | not in code yet |
| Failed | The message could not be sent; the booking stays (R6) | not in code yet (BookingResult.notificationFailed) |

## Rooms

Job: knows which rooms the hotel sells.

| Word | Meaning here |
|---|---|
| Room | R8: number, type, nightly price, in or out of service |
| Room type | Standard or Deluxe |
| Nightly price | The price of one night for a room type |
| Out of service | The room is not offered to guests for a while |

Rules this context owns:
- A room that is out of service is not offered to guests.
- The nightly price depends on the room type.

Needs from other contexts: nothing.
Tells other contexts: nothing (Reservations asks it which rooms exist).

## Reservations

Job: decides whether a guest gets a room for some nights, and keeps every reservation.

| Word | Meaning here |
|---|---|
| Stay | Check-in to check-out, half-open: 12–14 Nov = the nights of the 12th and 13th |
| Reservation | Guest + room number + stay + status, with an id such as R101 |
| Confirmed | The room is promised to this guest for these nights |
| Cancelled | The promise is withdrawn; the nights are free again |
| Guest | The person who books |
| Book | Ask for a room for a stay |
| Cancel | Withdraw a reservation |
| Free rooms | Rooms with no Confirmed reservation sharing a night of the stay |

Rules this context owns:
- A room never has two Confirmed reservations that share a night.
- Check-out must be after check-in.
- Cancelling a reservation frees its nights for new bookings.

Needs from other contexts: the list of rooms (Rooms); from P17, take a deposit (Payments).
Tells other contexts: ReservationConfirmed (Notifications).

## Payments

Job: takes deposits and records whether they were paid.

| Word | Meaning here |
|---|---|
| Deposit | 30% of the stay's price, taken when the guest books |
| Paid | The deposit was taken |
| Declined | The deposit could not be taken |

Rules this context owns:
- The deposit is 30% of the stay's price.
- Only a Paid deposit can be refunded.

Needs from other contexts: the nightly price (Rooms).
Tells other contexts: nothing (it answers Paid or Declined to Reservations).

## Notifications

Job: tells guests what happened, by email or SMS.

| Word | Meaning here |
|---|---|
| Confirmation message | The email or SMS that confirms a booking |
| Sent | The message reached the provider |
| Failed | The message could not be sent |

Rules this context owns:
- A failed message is recorded as Failed and never changes the reservation.

Needs from other contexts: nothing (it receives the ReservationConfirmed event).
Tells other contexts: nothing.

## Same word, different meaning

| Word | Rooms | Reservations | Payments | Notifications |
|---|---|---|---|---|
| Room | R8: Deluxe, nightly price, out of service | Just the number R8 on a reservation | Not used | Text in the message: "Room R8" |
| Status | In service / out of service | Confirmed / Cancelled | Paid / Declined | Sent / Failed |
| Cancel | Take a room off sale | Withdraw a reservation | Refund a deposit | Not used |

If Notifications could set a reservation's status to Failed, a failed SMS would overwrite Confirmed and Maya would lose R7 because of a message, which breaks R6.

## Rule owners

| Card | Rule | Owner | Why this owner |
|---|---|---|---|
| 1 | A room never has two Confirmed reservations that share a night. | Reservations | It keeps every reservation of the room, so it can check them all together. |
| 2 | Check-out must be after check-in. | Reservations | The stay belongs to the reservation; no other data is needed. |
| 3 | Cancelling a reservation frees its nights for new bookings. | Reservations | Only Reservations keeps the status that blocks or frees the nights. |
| 4 | A room that is out of service is not offered to guests. | Rooms | Rooms keeps whether each room is in service. |
| 5 | The nightly price depends on the room type. | Rooms | Rooms keeps the room types and their prices. |
| 6 | The deposit is 30% of the stay's price. | Payments | Money rules belong to Payments; it asks Rooms for the nightly price. |
| 7 | Only a Paid deposit can be refunded. | Payments | Payments keeps each deposit's status. |
| 8 | A failed message is recorded as Failed and never changes the reservation. | Notifications | Notifications keeps each message's status; it never writes reservations. |

## Between contexts

### Reservations → Notifications: ReservationConfirmed (event)

Sent when: a reservation is saved as Confirmed.

Fields:
- reservationId: R101
- guestEmail: maya@example.com
- roomNumber: R7
- checkIn: 2026-11-12
- checkOut: 2026-11-14

Reservations does not wait for an answer. A failed message never changes R101 (rule R6).

Never crosses: Reservations' list of reservations. Notifications never reads it.

### Reservations → Rooms: which rooms exist? (question)

Sent when: the app starts and whenever free rooms are searched or a room is booked.

What Reservations sends: nothing but the question.

The answer and its fields: each room's number and type (R7 Standard, R8 Deluxe).

Never crosses: prices and out-of-service plans; Rooms never sees reservations.

### Reservations → Payments: take a deposit (question, from P17)

Sent when: a reservation is held and the deposit must be taken.

What Reservations sends:
- reservationId: R101
- amountCents: the deposit, 30% of the stay's price

The answer and its fields: Paid or Declined.

Never crosses: card details stay in Payments; Payments never reads or changes reservations.
