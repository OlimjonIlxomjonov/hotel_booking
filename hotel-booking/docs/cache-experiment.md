# Cache experiment: the free-room search

PostgreSQL is the source of truth. Redis keeps copies of search answers for 30 seconds.

## Measurements

1,000 searches for 12–14 Nov, one after another, with the measurement tool (`dart run tool/measure.dart`).
Times from our MacBook (Apple Silicon), PostgreSQL 15 and Redis 8 running locally.

| Run | Searches | Database queries | Cache hits | Average | p95 |
|---|---|---|---|---|---|
| No cache | 1,000 | 2,000 | 0 | 1.0 ms | 1.3 ms |
| Cache-aside, TTL 30 s | 1,000 | 2 | 999 | 0.6 ms | 0.9 ms |

Both runs meet S1 (p95 ≤ 1 second) here, with two rooms and one user.
The cache removed 1,998 of 2,000 database queries; with 40 rooms it would remove 39,960 of 40,000.

## Stale result (Step 5, before invalidation)

1. Empty cache. Search 12–14 Nov: R7 and R8 (a miss: the answer is cached for 30 s).
2. Maya books R7 for 12–14 Nov: 201 R101.
3. Search again within 30 s: R7 and R8. STALE: R7 is booked.
4. Omar asks for R7 for 13–15 Nov: 409 Unavailable. Booking reads PostgreSQL,
   not the cache, so the booking rule still holds.

## After invalidation (Step 6)

The same four requests after adding `cache.invalidate()` to a successful POST and DELETE:

1. Search 12–14 Nov: R7 and R8 (miss, cached under availability:v0:...).
2. Maya books R7: 201 R101, and availability:version goes up to 1.
3. Search again: only R8. The new key availability:v1:... misses and PostgreSQL answers.
4. Omar asks for R7: 409 Unavailable.

Removing the invalidate line from POST makes the test "a booking and a cancel make the next search fresh" fail.

## Hot key and the next bottleneck (Step 7)

- New Year: everyone searches 31 Dec–2 Jan, so one key answers almost every search:
  availability:v{version}:2026-12-31:2027-01-02. Measured: 1,000 searches, 2 database queries, 999 hits.
- Every booking raises the version, so in a busy sale each booking throws that copy away and the next
  search asks PostgreSQL again. After Nora booked R8 for New Year, KEYS showed the new key
  availability:v1:2026-12-31:2027-01-02 next to the old v0 keys, which disappear after their 30 seconds.
- Searches now cost Redis, not PostgreSQL. What is left for PostgreSQL is POST /reservations:
  3 questions per booking, and they must be exact. Two bookings for R7 at the same moment can still
  both pass the check. That is the next bottleneck: P09.
