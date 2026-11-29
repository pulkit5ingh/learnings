# Chapter 12 — Advanced Query Optimization & Execution Plans

Moving from "I can write SQL" to "I can look at a slow production query and explain exactly why it's slow." A major Senior Backend / Tech Lead skill.

---

## 1. The Query Optimization Mindset

`users = 10 million rows`, `orders = 100 million rows`, and this takes 4 seconds:

```sql
SELECT * FROM orders WHERE user_id = '123';
```

Don't immediately say "add an index." Ask:

```text
Why is it slow?
↓
What is PostgreSQL actually doing?
↓
How many rows does it scan?
↓
Is the estimate correct?
↓
Is the index useful?
↓
Is the query returning too much data?
```

`EXPLAIN` and `EXPLAIN ANALYZE` answer this.

---

## 2. Recap — plan reading basics

The basics of reading a plan were covered in [Chapter 10](10-indexes-query-performance.md) (indexes) and [Chapter 11](11-explain-analyze-query-optimization.md) (`EXPLAIN ANALYZE`). This chapter builds on them. A quick refresher:

| Concept | What to remember |
|---|---|
| `EXPLAIN` vs `EXPLAIN ANALYZE` | `EXPLAIN` shows the plan without running it. `EXPLAIN ANALYZE` runs the query and reports real timings and row counts |
| `cost=0.43..120.12` | Planner cost units, **not** milliseconds. Real timing is `actual time=...` |
| Estimated vs actual rows | `rows=100` vs `actual rows=100000` means stale or missing statistics → run `ANALYZE table;` |
| Seq Scan | Not automatically bad. When a filter matches most of the table, reading it straight through is cheaper than 800k index lookups |
| Index Scan | Few matching rows, fetched via the index |
| Bitmap Index Scan → Bitmap Heap Scan | Many matching rows. Collect locations, then read table pages in order |
| Index-Only Scan | Every needed column is in the index, so table rows aren't fetched (needs an up-to-date visibility map, see [Chapter 10 §27](10-indexes-query-performance.md)) |
| Covering index | `CREATE INDEX ... ON orders(user_id) INCLUDE (created_at, status)`: extra payload columns enable index-only scans |
| Composite index order | `(user_id, created_at DESC)` serves `WHERE user_id = ? ORDER BY created_at DESC`. `(created_at, user_id)` does not |
| Leftmost prefix | `(user_id, created_at, status)` helps `WHERE user_id = ?` but not `WHERE status = ?` alone |
| FK columns | PostgreSQL indexes primary keys automatically, **not** foreign-key columns. Forgetting `orders(user_id)` is a classic production mistake |
| Nested Loop | Great when the outer side is small and the inner side has an index. Terrible for millions × millions without one |
| Hash Join | Builds a hash table from one side, probes with the other. Good for large equality joins |
| Merge Join | Both inputs sorted on the join key, then merged |

The planner picks among these based on **estimated** cost. Most bad plans come from bad estimates, which is why the rest of this chapter focuses on what the planner knows and how to help it.

---

## 3. A Very Important Example

`orders = 100 million rows`:

```sql
SELECT *
FROM orders
WHERE user_id = 'u123'
ORDER BY created_at DESC
LIMIT 20;
```

Weak: `CREATE INDEX idx_orders_user ON orders(user_id);` — finds the user's orders but may still need to sort many rows.

Better: `CREATE INDEX idx_orders_user_created ON orders(user_id, created_at DESC);` — find user → already ordered by created_at → take first 20. No large sort required. A classic production optimization.

---

## 4. OFFSET Pagination Problem

```sql
SELECT *
FROM orders
ORDER BY created_at DESC
LIMIT 20 OFFSET 1_000_000;
```

The database may still need to walk past a huge number of rows. Performance degrades as offset grows (`OFFSET 20 → 10,000 → 1,000,000`).

---

## 5. Keyset Pagination

```sql
SELECT *
FROM orders
WHERE created_at < :lastCreatedAt
ORDER BY created_at DESC
LIMIT 20;
```

with `CREATE INDEX idx_orders_created ON orders(created_at DESC);` — "give me the next 20 rows after this cursor." Scales much better for large datasets.

---

## 6. Tie-Breaker in Keyset Pagination

Don't rely only on `created_at` — multiple rows can share a timestamp.

```sql
SELECT *
FROM orders
WHERE (created_at, id) < (:createdAt, :id)
ORDER BY created_at DESC, id DESC
LIMIT 20;
```

```sql
CREATE INDEX idx_orders_created_id
ON orders(created_at DESC, id DESC);
```

Deterministic pagination.

---

## 7. Partial Index

`payments = 100 million`, only `2 million = SUCCESS`, and most queries filter `WHERE status = 'SUCCESS' AND user_id = ?`:

```sql
CREATE INDEX idx_payments_success_user
ON payments(user_id)
WHERE status = 'SUCCESS';
```

The index only contains relevant rows — dramatically smaller.

---

## 8. Partial Index + Query Matching

The query must logically match the partial-index predicate:

```sql
CREATE INDEX idx_active_users_email
ON users(email)
WHERE deleted_at IS NULL;
```

```sql
SELECT *
FROM users
WHERE email = 'x@example.com'
AND deleted_at IS NULL;
```

can use the index. Particularly useful for soft-delete systems (see [Chapter 7 §9](07-production-schema-design.md)).

---

## 9. LIKE Queries

`WHERE name LIKE 'Pulkit%'` — a normal B-tree index can potentially help with prefix searches (depending on collation/operator class). `WHERE name LIKE '%kit%'` starts with a wildcard — a normal B-tree generally can't efficiently use that.

For substring/fuzzy search, `pg_trgm`:

```sql
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX idx_users_name_trgm
ON users
USING GIN(name gin_trgm_ops);
```

Now `WHERE name ILIKE '%kit%'` can be accelerated.

---

## 10. Statistics and Cardinality

`status: ACTIVE 99%, FAILED 1%` — low selectivity. `user_id` with millions of distinct users has much higher selectivity. The planner uses statistics to estimate how many rows a condition returns — **cardinality estimation**. Bad estimates produce bad plans.

---

## 11. Extended Statistics

Correlated columns like `country` and `city` (e.g. `country = India` implies certain cities) — PostgreSQL can use extended statistics to better estimate correlated columns:

```sql
CREATE STATISTICS user_location_stats
ON country, city
FROM users;
```

```sql
ANALYZE users;
```

Useful when planner estimates are consistently wrong due to column correlations.

---

## 12. CTE Optimization

```sql
WITH active_users AS (
    SELECT * FROM users WHERE status = 'ACTIVE'
)
SELECT * FROM active_users WHERE age > 25;
```

Modern PostgreSQL can often optimize/inline CTEs when appropriate. Explicit control:

```sql
WITH active_users AS MATERIALIZED (...)
WITH active_users AS NOT MATERIALIZED (...)
```

Don't assume "CTE always creates a temporary table" — outdated for modern PostgreSQL.

---

## 13. Query Optimization Workflow

1. Get the actual query.
2. Run `EXPLAIN (ANALYZE, BUFFERS) ...`
3. Look for `actual time`, `actual rows`, `estimated rows`, `loops`.
4. Check Seq Scan / Index Scan / Bitmap Scan / join strategy / sort.
5. Look for huge estimate mismatches.
6. Check indexes.
7. Check whether the query returns too much data.
8. Add/change index if justified.
9. Run `EXPLAIN ANALYZE` again.
10. Compare actual performance.

---

## 14. BUFFERS

```sql
EXPLAIN (ANALYZE, BUFFERS)
SELECT ...
```

```text
Buffers:
  shared hit=1000
  shared read=200
```

`shared hit` — pages found in shared buffers/cache. `shared read` — pages read from storage into shared buffers. Helps distinguish CPU/query-plan problems from I/O-heavy queries.

---

## 15. Don't Optimize Blindly

Query takes 200ms; a complicated index brings it to 190ms but adds 20GB and slows writes — maybe not worth it. Optimization trades off read performance, write performance, storage, memory, and complexity. A very important Tech Lead mindset.

---

## 16. TypeORM QueryBuilder + Optimization

```ts
const orders = await repository
  .createQueryBuilder('order')
  .where('order.userId = :userId', { userId })
  .orderBy('order.createdAt', 'DESC')
  .take(20)
  .getMany();
```

If slow, don't blame TypeORM first:

```text
TypeORM → SQL → EXPLAIN ANALYZE → Execution plan
```

Then optimize the actual bottleneck.

---

## 17. Raw SQL Is Sometimes Better

For `DISTINCT ON`, `FOR UPDATE SKIP LOCKED`, complex window functions, special indexes — don't force everything through repository methods:

```ts
const result = await dataSource.query(`SELECT ...`);
```

> Don't use raw SQL because the ORM is unfamiliar. Use it because SQL is the right tool for the query.

---

## 18. The 100-Million-Row Question

> "You have a 100-million-row orders table. This query is slow: `WHERE user_id = ? ORDER BY created_at DESC LIMIT 20`. What do you do?"

1. `EXPLAIN ANALYZE`
2. Check estimated vs actual rows
3. Verify composite index `(user_id, created_at DESC)`
4. Check whether the query selects unnecessary columns
5. Consider covering/index-only strategy
6. Use keyset pagination for subsequent pages
7. Check table/index bloat and statistics
8. Consider partitioning only if the access/retention pattern justifies it

> Partitioning isn't the first answer — first fix the query and indexing.

---

## 19. The Senior-Level Mental Model

```text
Query
  ↓
Planner
  ↓
Execution Plan
  ↓
Rows estimated?
  ↓
Rows actually returned?
  ↓
Correct scan?
  ↓
Correct join?
  ↓
Correct index?
  ↓
Too much data?
  ↓
I/O?
  ↓
CPU?
  ↓
Fix
  ↓
Measure again
```

Not "add an index" but "let's inspect the execution plan and identify the bottleneck first." The difference between junior and senior optimization.

---

## Interview challenge

`orders = 200 million rows`:

```sql
SELECT id, total, created_at
FROM orders
WHERE user_id = $1
AND status = 'PAID'
ORDER BY created_at DESC
LIMIT 20;
```

Current index: `CREATE INDEX idx_orders_user ON orders(user_id);`

1. What composite index would you consider?
2. Should `status` be in the index?
3. Where should `created_at` go?
4. Could `INCLUDE` help?
5. What would you check in `EXPLAIN ANALYZE`?
6. Would you use OFFSET or keyset pagination for page 100,000?


<details>
<summary>Answers</summary>

1. `CREATE INDEX CONCURRENTLY idx_orders_user_paid_created ON orders (user_id, created_at DESC) WHERE status = 'PAID';` if the query always filters `PAID`. Otherwise use `(user_id, status, created_at DESC)`. Use `CONCURRENTLY` on a 200M-row table so writes aren't blocked during the build.
2. Yes, either as the second key column (equality filter before the sort column) or as the partial-index `WHERE`. Leaving it out means reading the user's non-PAID rows and discarding them.
3. Last, after the equality columns, in `DESC` order to match `ORDER BY created_at DESC`. Then the index returns rows already sorted and `LIMIT 20` stops early.
4. Yes: `INCLUDE (id, total)` lets the query be answered by an **Index Only Scan**, with no heap fetches, as long as the table is well vacuumed (`Heap Fetches` near 0). The trade-off is a bigger index.
5. Look for an `Index Scan` / `Index Only Scan` with no separate `Sort` node, estimated vs actual rows, `Heap Fetches`, `Buffers: shared hit/read`, and total `actual time`. Test with your heaviest user too.
6. Keyset. `OFFSET 2,000,000` still reads and throws away 2M rows. Keyset uses `WHERE (created_at, id) < ($last_created_at, $last_id) ORDER BY created_at DESC, id DESC LIMIT 20`, which costs the same on page 1 and page 100,000. Add `id` to the index as a tie-breaker.

</details>

---

<!-- nav -->
[← 11 EXPLAIN ANALYZE](11-explain-analyze-query-optimization.md) · [Index](index.md) · [13 Window Functions & UPSERT →](13-window-functions-upsert-interview-queries.md)
