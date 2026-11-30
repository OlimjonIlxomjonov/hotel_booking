# How far behind the replica runs

Measured on our MacBook with two local PostgreSQL 15 servers (Docker is not installed here): the
primary on port 5434 and a streaming replica on port 5433, made with
`pg_basebackup -R -X stream -S replica`, the same steps the replica service in docker-compose.yml runs.
The app ran with `HOTEL_DB_PORT=5434` (the replica is read on `HOTEL_REPLICA_PORT`, default 5433).

Checks: `pg_stat_replication` on the primary showed `streaming | async`, `pg_is_in_recovery()` on the
replica was `t`, and an INSERT on the replica failed with
`cannot execute INSERT in a read-only transaction`.

| Moment | replay_lag | bytes_behind |
| --- | --- | --- |
| Nothing happening | (empty: fully caught up) | 0 |
| Straight after inserting 200 000 rows | 0.3 ms – 44 ms (an old value) | 32 090 320 |
| One second later | 66 – 74 ms | 0 |

Three bursts took 106, 147 and 105 ms until the replica had the last row.

Straight after a large write we trust `bytes_behind`: it is the distance between two positions in the
same log, right now. `replay_lag` is the lag of the last change the replica confirmed, so right after
a burst it still shows the old, quiet figure.

So a read sent to the replica within about 100–150 ms of a large write can miss it, and a read within
a millisecond or two of a single booking can too.

## When the replica stops

- Asynchronous (how P12 leaves the hotel): with the replica stopped, `GET /reservations/R101` still
  answered 200 with `Hotel-Read-From: primary` (the app logged "The replica did not answer ...;
  reading from the primary"), and booking Nora R7 answered `201 in 0.0066 s`. Bookings never needed
  the replica.
- With `synchronous_standby_names = '*'` and `synchronous_commit = remote_apply`: Nora's R8 booking
  took `201 in 0.0064 s` and the replica had it at once. Then, with the replica stopped, Ali's booking
  got no answer (`000 in 10.01 s`, curl gave up); `pg_stat_activity` showed the COMMIT waiting on
  `SyncRep`, and counting Ali's bookings gave 0. After starting the replica the count became 1:
  Ali has a booking he was never told about. Settings were reset; `sync_state` is `async` again.

## What one single-row commit cost

`\timing` in psql, 20 single-row INSERTs, both servers on one laptop:

| Setting | Time per commit |
| --- | --- |
| Do not wait for the replica | 0.15 – 0.25 ms |
| Wait until the replica has it on disk (on) | 0.23 – 0.33 ms |
| Wait until the replica has applied it (remote_apply) | 0.28 – 0.45 ms |

Between two cities every booking would also pay a network round trip.
