# Quality scenarios

## Stakeholders

| Who | What they care about |
|---|---|
| Guest | Finds a free room quickly; never loses a booking |
| Receptionist | Never promises one room twice; can cancel at the desk |
| Hotel manager (domain expert) | Knows the rules; wants deposits and SMS soon |
| Development team | Can change one area without breaking the others |
| Email/SMS and payment providers | Outside systems that can be slow or down |

## S1 · Performance: the free-room search stays fast

| Part | S1 |
|---|---|
| Source | 200 guests |
| Stimulus | They search free rooms for 12–14 Nov |
| Environment | Within one minute, normal operation |
| Artifact | The free-room search in BookingService (findFreeRooms) |
| Response | Every guest gets the correct free rooms |
| Measure | p95 response time ≤ 1 second |
| Checked in | P08 (cache), P23 (load test) |

## S2 · Data integrity: no double booking

| Part | S2 |
|---|---|
| Source | 100 pairs of guests |
| Stimulus | Both guests of a pair book the same room for the same nights at the same moment |
| Environment | Normal operation, requests arrive concurrently |
| Artifact | BookingService.reserve and the reservation store |
| Response | Exactly one Confirmed reservation per pair; the other guest gets Unavailable |
| Measure | 0 double bookings out of 100 pairs |
| Checked in | P09 |

## S3 · Availability: a failed message keeps the booking

| Part | S3 |
|---|---|
| Source | The email provider |
| Stimulus | It stops answering |
| Environment | For 10 minutes, during normal bookings |
| Artifact | BookingService.reserve and the notification sender |
| Response | Every valid booking is still Accepted and saved; the failed message is reported |
| Measure | 0 lost bookings; every failed message is counted |
| Checked in | P04 (R6 test, done) and P10 |

## S4 · Security: a guest sees only their own reservations

| Part | S4 |
|---|---|
| Source | A guest (attacker) |
| Stimulus | Tries 100 times to read another guest's reservation |
| Environment | Normal operation, through the public API |
| Artifact | The reservation lookup |
| Response | Every attempt is refused |
| Measure | 0 reservations shown to the wrong guest |
| Checked in | P21 |

## S5 · Modifiability: SMS without touching booking

| Part | S5 |
|---|---|
| Source | The hotel manager |
| Stimulus | Asks for SMS confirmations |
| Environment | Development time |
| Artifact | The notification code |
| Response | SMS is added as a new sender; BookingService is not edited |
| Measure | BookingService unchanged; at most 2 files change |
| Checked in | P04 (SMS sender, done) |

## S6 · Sustainability: less energy per search

| Part | S6 |
|---|---|
| Source | The development team |
| Stimulus | Runs the same 1,000 searches before and after a change |
| Environment | The same laptop and the same data |
| Artifact | The free-room search |
| Response | The search uses less energy after the change |
| Measure | At least 20% fewer watt-hours per 1,000 completed searches |
| Checked in | P08, P24 |
