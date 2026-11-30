# API check: seven requests against PostgreSQL

Start from an empty database (`docker compose down -v`, then `docker compose up -d`), then start the app in a second terminal with `dart run bin/main.dart`.

On our Mac there is no Docker, so the same `db/init.sql` was loaded into a local PostgreSQL 15 (Homebrew) with the database, user and password `hotel`. The app connects to localhost:5432 either way.

Run each request from the hotel-booking folder. curl prints the body, then the status code (on Windows use curl.exe).

## 1. Search 12–14 Nov: R7 and R8 are free ✓

```text
curl -s -w "\n%{http_code}\n" "http://localhost:5080/rooms/availability?checkIn=2026-11-12&checkOut=2026-11-14"
```

Expected (and got):

```text
{"checkIn":"2026-11-12","checkOut":"2026-11-14","rooms":[{"number":"R7","type":"Standard"},{"number":"R8","type":"Deluxe"}],"next":null}
200
```

## 2. Maya books R7 for 12–14 Nov ✓

```text
curl -s -w "\n%{http_code}\n" -X POST -H "Content-Type: application/json" --data "@docs/requests/maya-r7.json" http://localhost:5080/reservations
```

Expected (and got):

```text
{"id":"R101","status":"Confirmed","notificationFailed":false}
201
```

## 3. Omar asks for R7 for 13–15 Nov: the night of the 13th is Maya's ✓

```text
curl -s -w "\n%{http_code}\n" -X POST -H "Content-Type: application/json" --data "@docs/requests/omar-r7.json" http://localhost:5080/reservations
```

Expected (and got):

```text
{"title":"Unavailable","status":409,"detail":"The room is booked for at least one night of this stay."}
409
```

## 4. Omar asks for R8 for 15–15 Nov: no night at all ✓

```text
curl -s -w "\n%{http_code}\n" -X POST -H "Content-Type: application/json" --data "@docs/requests/omar-r8.json" http://localhost:5080/reservations
```

Expected (and got):

```text
{"title":"InvalidDates","status":400,"detail":"checkOut must be after checkIn."}
400
```

## 5. Search 12–14 Nov again: only R8 is free ✓

```text
curl -s -w "\n%{http_code}\n" "http://localhost:5080/rooms/availability?checkIn=2026-11-12&checkOut=2026-11-14"
```

Expected (and got):

```text
{"checkIn":"2026-11-12","checkOut":"2026-11-14","rooms":[{"number":"R8","type":"Deluxe"}],"next":null}
200
```

## 6. Cancel R101 ✓

```text
curl -s -w "\n%{http_code}\n" -X DELETE http://localhost:5080/reservations/R101
```

Expected (and got):

```text
204
```

## 7. Cancel R101 a second time ✓

```text
curl -s -w "\n%{http_code}\n" -X DELETE http://localhost:5080/reservations/R101
```

Expected (and got):

```text
{"title":"NotFound","status":404,"detail":"There is no confirmed reservation R101."}
404
```

## Restart check: the booking survives ✓

## 8. Maya books R7 for 12–14 Nov again

```text
curl -s -w "\n%{http_code}\n" -X POST -H "Content-Type: application/json" --data "@docs/requests/maya-r7.json" http://localhost:5080/reservations
```

```text
{"id":"R102","status":"Confirmed","notificationFailed":false}
201
```

## 9. Stop the app (Ctrl+C in its terminal) and start it again

## 10. After the restart, search 12–14 Nov: R7 is still booked

```text
curl -s -w "\n%{http_code}\n" "http://localhost:5080/rooms/availability?checkIn=2026-11-12&checkOut=2026-11-14"
```

```text
{"checkIn":"2026-11-12","checkOut":"2026-11-14","rooms":[{"number":"R8","type":"Deluxe"}],"next":null}
200
```

R7 is still booked after the restart: the reservation lives in PostgreSQL, not in the app's memory.

## The reservations table after the restart check

```text
SELECT id, guest_name, room, check_in, check_out, status FROM reservations ORDER BY id;

  id  | guest_name | room |  check_in  | check_out  |  status
------+------------+------+------------+------------+-----------
 R101 | Maya       | R7   | 2026-11-12 | 2026-11-14 | Cancelled
 R102 | Maya       | R7   | 2026-11-12 | 2026-11-14 | Confirmed
(2 rows)
```
