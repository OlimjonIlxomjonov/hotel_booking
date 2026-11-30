# The interleaving that double-books R7

## What I ran

`tool/race_http.dart` sends two `POST /reservations` for room R7, 2026-11-12 to
2026-11-14, at the same moment: one for Maya, one for Omar (500 ms later). The app
runs with `HOTEL_SLOW_STEP=1`, the database has the id sequence but no exclusion constraint yet.

```
Two bookings for R7, 2026-11-12 to 2026-11-14, sent at the same moment.

Maya -> 201 Created {"id":"R101","status":"Confirmed","notificationFailed":false}
Omar -> 201 Created {"id":"R102","status":"Confirmed","notificationFailed":false}

Confirmed reservations for R7 on 12-14 Nov: 2
DOUBLE BOOKED: the room has two confirmed reservations for the same nights.
```

```
  id  | room |  check_in  | check_out  |  status
------+------+------------+------------+-----------
 R101 | R7   | 2026-11-12 | 2026-11-14 | Confirmed
 R102 | R7   | 2026-11-12 | 2026-11-14 | Confirmed
```

## The interleaving, statement by statement

| # | Maya's request | Omar's request | What the database holds |
|---|---|---|---|
| 1 | `BEGIN` (her unit of work) | | no confirmed reservation for R7 |
| 2 | `SELECT count(*)` overlap -> 0 | | unchanged |
| 3 | | `BEGIN` (his unit of work, 0.5 s later) | unchanged |
| 4 | | `SELECT count(*)` overlap -> 0 | unchanged: Maya has inserted nothing yet (she is in the 1 s gap) |
| 5 | `nextval` -> R101, `INSERT R101` | | R101 exists, uncommitted and invisible to Omar |
| 6 | | `nextval` -> R102, `INSERT R102` | both rows exist, each invisible to the other |
| 7 | `COMMIT` | | R101 is now visible to everyone |
| 8 | | `COMMIT` | R101 and R102 are both Confirmed for the same nights |

Both requests read "no clash", and both were telling the truth when they read it.
The gap between step 2 and step 5 is the whole bug: the check and the save are two
separate statements, and another transaction fits between them.

## Which anomaly this is

Write skew: each transaction reads the same set (the confirmed reservations that overlap
the stay), finds it empty, and then inserts a different row. It is not a lost update,
because neither request overwrote the other's row. Repeatable Read does not stop it: it
only promises that rows you read do not change under you, and no row either request read
changed. Serializable would stop it by aborting one transaction.

## The invariant this breaks

> A room never has two Confirmed reservations covering the same night.

## Why locking the reservation rows cannot fix it

`SELECT ... FOR UPDATE` locks the rows a query returns, and at step 2 the overlap query
returns no rows. You cannot lock a row that does not exist yet. That is why Step 5 locks a
guard row instead.

## The four repairs, and what each one cost

| Repair | Did it stop the double booking? | What it cost, measured |
|---|---|---|
| In-process lock (the list store checks and adds with no await in between) | With one instance, yes (`--race`: "Only one guest has R7."). With two, no: Maya on :5080 and Omar on :5081 both got 201 (R103, R104). | Nothing, and it is worth nothing once there are two processes. |
| `SELECT ... FOR UPDATE` on a guard row | Yes | Omar waited **0.90 seconds** (0.13 s to 1.03 s) at his `FOR UPDATE` for a room he was never going to get. Every booking for a room queues behind the one in front. |
| Optimistic version checking | Yes | **Nobody waited.** Both read `version = 0`; Omar's `UPDATE ... WHERE version = 0` matched 1 row, Maya's matched 0 rows at 1.03 s, so she rolled back and did the whole check again (then refused). |
| Exclusion constraint | Yes, also across two instances (R107 201, Omar 409) | Only covers a rule inside one table; the violation (SQLSTATE 23P01) must be mapped to a readable 409; it would not switch on until the duplicate rows were cleaned up. |

A rule that several processes must obey has to live in the thing they share: the database.

### FOR UPDATE, both sessions in time order

```
0.02s Maya BEGIN
0.02s Maya FOR UPDATE returned (holds the lock)
0.03s Maya overlap check sees 0
0.13s Omar BEGIN, FOR UPDATE ... waiting
1.03s Maya INSERT R101, COMMIT
1.03s Omar wait ended, holds the lock
1.03s Omar overlap check sees 1 -> refuses: Unavailable
Confirmed for R7: 1
```

### Optimistic version, both sessions in time order

```
0.02s Maya BEGIN, reads version = 0
0.02s Maya overlap check sees 0
0.14s Omar BEGIN, reads version = 0
0.14s Omar overlap check sees 0
0.14s Omar UPDATE ... WHERE version = 0 matched 1 row
0.14s Omar INSERT R102, COMMIT
1.03s Maya UPDATE ... WHERE version = 0 matched 0 rows
1.03s Maya retry: version = 1
1.03s Maya retry: overlap check sees 1 -> refuses: Unavailable
Confirmed for R7: 1
```

## What it took to turn the constraint on

The table still held the double booking from the race (R105 and R106), and PostgreSQL refused:

```
ERROR:  could not create exclusion constraint "reservations_no_overlap"
DETAIL:  Key (room, daterange(check_in, check_out, '[)'::text))=(R7, [2026-11-12,2026-11-14)) conflicts with key (room, daterange(check_in, check_out, '[)'::text))=(R7, [2026-11-12,2026-11-14)).
```

So R106 was cancelled first (`UPDATE reservations SET status = 'Cancelled' WHERE id = 'R106'`),
then the `ALTER TABLE` ran. A direct `INSERT` in psql that bypasses the app is now refused:

```
ERROR:  conflicting key value violates exclusion constraint "reservations_no_overlap"
```

## What I kept

The exclusion constraint, with the pre-check left in front of it. The constraint is the only
repair that no code path can forget (a new endpoint, a job, a script, psql). The pre-check
keeps the ordinary case answering a clean `409 Unavailable`.
