# Requirements: hotel booking app, version 1

## R1 Search
A guest or receptionist can list the rooms that are free for given dates.
Check: empty hotel, 12–14 November → R7, R8.

## R2 Book
A guest or receptionist can book a free room. The app answers with a reservation id.
Check: Maya books R7 for 12–14 November → Accepted R101.

## R3 No Clash
A room never has two Confirmed bookings on the same night. Check-out must be after check-in.
Check: Omar asks for R7 on 13–15 → Unavailable. 15–15 → InvalidDates.

## R4 Cancel 
A booking can be cancelled. It is kept as Cancelled and no longer blocks the room.
Check: Maya cancels R101 → R7 is free again for 12–14.

## R5 View 
A booking can be looked up by its id.
Check: R101 → Maya, R7, 12–14 November, Confirmed.


## R6 Failed message
If the confirmation cannot be sent, the booking stays saved and Accepted, and the failure is reported.
Check: the sender fails for Maya's R7 12–14 November → Accepted R101, notificationFailed = true, the store still has 1 reservation.
