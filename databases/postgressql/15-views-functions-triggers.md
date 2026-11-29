# Chapter 15 — Views, Functions, Triggers & Choosing PostgreSQL Features

PostgreSQL features that live **inside** the database: views, materialized views, functions and triggers. Then, how to pick the right PostgreSQL feature for a requirement, and when to step outside the ORM.

---

## 1. Where the other "advanced" features are covered

| Feature | Chapter |
|---|---|
| CTEs (`WITH ...`) | [Chapter 4 §15–17](04-aggregations-groupby-having-subqueries-ctes.md) |
| Window functions, `ROW_NUMBER()`, `RANK()`, `LAG()`/`LEAD()` | [Chapter 13](13-window-functions-upsert-interview-queries.md) |
| UPSERT / `ON CONFLICT` / `EXCLUDED` | [Chapter 13 §18–21](13-window-functions-upsert-interview-queries.md) |
| JSONB, arrays, full-text search, trigram, pgvector | [Chapter 14](14-jsonb-arrays-search-extensions.md) |
| Keyset / cursor pagination | [Chapter 12 §4–6](12-advanced-query-optimization.md) |
| Partitioning | [Chapter 23 §14–20](23-scaling-database-architecture.md) |

---

## 2. Views

A view is a **saved query** with a name. It stores no data, and every read runs the underlying query.

```sql
CREATE VIEW active_customer_totals AS
SELECT
    u.id,
    u.name,
    COUNT(o.id)   AS order_count,
    SUM(o.amount) AS total_spent
FROM users u
JOIN orders o ON o.user_id = u.id
WHERE u.is_active = true
  AND o.status = 'PAID'
GROUP BY u.id, u.name;
```

```sql
SELECT * FROM active_customer_totals WHERE total_spent > 10000;
```

Why use one:

- **Reuse:** one definition of "active customer totals" instead of copies in five services.
- **Security:** grant `SELECT` on the view but not on the base tables, e.g. to hide `password_hash` (see [Chapter 22](22-roles-permissions-tooling.md)).
- **Stable interface:** you can refactor base tables while keeping the view's columns stable.

A view is **not a performance feature**. The planner inlines it into your query, so it is exactly as fast as the SQL inside it.

Simple single-table views are automatically *updatable* (`INSERT`/`UPDATE` through the view). Add `WITH CHECK OPTION` to stop writes that would fall outside the view's `WHERE`.

---

## 3. Materialized Views

Dashboard repeatedly calculates total sales, sales by country, sales by month, top products — expensive every time. A materialized view stores the result:

```sql
CREATE MATERIALIZED VIEW sales_summary AS
SELECT
    DATE_TRUNC('month', created_at) AS month,
    SUM(amount) AS total
FROM orders
WHERE status = 'PAID'
GROUP BY 1;
```

```sql
SELECT * FROM sales_summary;
```

Avoids recalculating the entire aggregation every time.

---

## 4. Refreshing materialized views

Not automatically current:

```sql
REFRESH MATERIALIZED VIEW sales_summary;
```

or, when requirements are satisfied:

```sql
REFRESH MATERIALIZED VIEW CONCURRENTLY sales_summary;
```

```text
Orders → expensive aggregation → Materialized View → Dashboard
```

Trades freshness for query speed.

---

## 5. View vs Materialized View

| | View | Materialized view |
|---|---|---|
| Stores data | No | Yes, a snapshot |
| Freshness | Always current | Stale until `REFRESH` |
| Read speed | Same as the underlying query | Fast, like reading a table |
| Indexable | No | Yes (`CONCURRENTLY` refresh needs a `UNIQUE` index) |
| Use for | Reuse, security, abstraction | Expensive dashboards and reports that tolerate staleness |

---

## 6. Database functions

```sql
CREATE FUNCTION calculate_discount(price NUMERIC)
RETURNS NUMERIC
AS $$
BEGIN
    RETURN price * 0.9;
END;
$$ LANGUAGE plpgsql;
```

```sql
SELECT calculate_discount(1000);
```

Don't put all business logic into database functions — use them only when database-side computation provides a real advantage.

A plain SQL function is often enough, and the planner can inline it:

```sql
CREATE FUNCTION order_total(p_order_id BIGINT)
RETURNS NUMERIC
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(SUM(quantity * unit_price), 0)
    FROM order_items
    WHERE order_id = p_order_id;
$$;
```

**Volatility matters:**

| Marker | Meaning | Example |
|---|---|---|
| `IMMUTABLE` | Same inputs → same output, forever | `lower(text)`. Required for use in an index expression |
| `STABLE` | Same output within one statement | Reads tables but doesn't modify them |
| `VOLATILE` (default) | Can change at any time or has side effects | `random()`, `now()` across statements, `INSERT`s |

Marking a function wrongly as `IMMUTABLE` can produce wrong results from indexes and caching.

---

## 7. Triggers

A trigger runs a function automatically on `INSERT`, `UPDATE` or `DELETE`.

The most common, and genuinely useful, trigger keeps `updated_at` correct no matter which code path changes the row:

```sql
CREATE FUNCTION set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_orders_updated_at
BEFORE UPDATE ON orders
FOR EACH ROW
EXECUTE FUNCTION set_updated_at();
```

An audit trigger, copying old values into a history table:

```sql
CREATE FUNCTION audit_order_status()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        INSERT INTO order_status_history (order_id, old_status, new_status, changed_at)
        VALUES (OLD.id, OLD.status, NEW.status, now());
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_orders_status_audit
AFTER UPDATE OF status ON orders
FOR EACH ROW
EXECUTE FUNCTION audit_order_status();
```

| | `BEFORE` trigger | `AFTER` trigger |
|---|---|---|
| Can modify `NEW` | Yes | No |
| Typical use | Defaults, normalisation, `updated_at` | Audit logs, derived tables |

Triggers run inside the same transaction as the statement that fired them, so if the trigger fails, the whole statement rolls back.

**The trade-off:** triggers make behaviour invisible. An `UPDATE` that silently cascades through triggers into other tables (and other triggers) is hard to debug and slows every write.

**Tech Lead rule:** use triggers deliberately for cross-cutting invariants (timestamps, audit) and keep business workflows in application code.

---

## 8. Running advanced SQL from TypeORM

QueryBuilder doesn't elegantly abstract every advanced construct — use raw SQL:

```ts
const result = await dataSource.query(`
  WITH user_totals AS (
    SELECT
      user_id,
      SUM(amount) AS total_spent
    FROM orders
    WHERE status = $1
    GROUP BY user_id
  )
  SELECT
    u.id,
    u.name,
    ut.total_spent
  FROM users u
  JOIN user_totals ut
    ON ut.user_id = u.id
  WHERE ut.total_spent > $2
`, ['PAID', 10000]);
```

`$1`, `$2` — still parameterized.

---

## 9. PostgreSQL feature selection

| Requirement | PostgreSQL feature |
|---|---|
| Normal relational data | Tables |
| Relationships | FK |
| Flexible fields | JSONB |
| JSONB search | GIN |
| Simple lists | ARRAY |
| Text search | Full-text search |
| Fuzzy matching | pg_trgm |
| Complex transformations | CTE |
| Ranking | Window functions |
| Repeated expensive aggregation | Materialized view |
| Huge time-series table | Partitioning |
| Atomic insert/update | UPSERT |
| Concurrency | Locks/transactions |
| Historical integrity | Constraints |

---

## 10. TypeORM doesn't expose everything elegantly

TypeORM gives: repository, QueryBuilder, entity, relations, transactions, migrations. PostgreSQL gives far more: CTEs, window functions, JSONB, GIN, GiST, trigram, materialized views, partitioning, extensions, advanced locking.

Don't expect the ORM to perfectly abstract every PostgreSQL feature.

> Senior backend engineers need both ORM knowledge and SQL knowledge.

---

## 11. Example: real analytics query

> For each user, show their latest order, total spending, and rank them by spending.

```sql
WITH user_stats AS (
    SELECT
        user_id,
        SUM(amount) AS total_spent,
        MAX(created_at) AS latest_order_at
    FROM orders
    WHERE status = 'PAID'
    GROUP BY user_id
)
SELECT
    u.id,
    u.name,
    us.total_spent,
    us.latest_order_at,
    RANK() OVER (ORDER BY us.total_spent DESC) AS spending_rank
FROM users u
JOIN user_stats us
    ON us.user_id = u.id
ORDER BY us.total_spent DESC;
```

Combines: CTE + GROUP BY + JOIN + MAX + Window Function + RANK + ORDER BY.

---

## 12. The senior backend mindset

Not "can TypeORM do this?" but "what is the correct SQL/data-access strategy?"

```text
Can Repository API express it cleanly?
  YES → Repository
  NO →
    Can QueryBuilder express it clearly?
      YES → QueryBuilder
      NO / PostgreSQL-specific → Parameterized raw SQL
```

---

## Chapter 15 interview questions

### Q1
Difference between a View and a Materialized View? When would you choose each?

### Q2
Why is a regular view not a performance optimisation?

### Q3
What does `REFRESH MATERIALIZED VIEW CONCURRENTLY` require, and why would you use it?

### Q4
What's the difference between `IMMUTABLE`, `STABLE` and `VOLATILE` functions? Why does it matter for indexes?

### Q5
Give one good use of a trigger and one bad one.

### Q6 — Senior-level

`5 billion events` with `created_at`, `user_id`, `event_type`, `payload JSONB`. Queries usually:

```sql
WHERE user_id = ?
AND created_at BETWEEN ? AND ?
```

and sometimes `WHERE payload @> ...`. A dashboard also needs daily event counts per type. How would you think about partitioning + indexes + JSONB GIN + retention + a materialized view before implementing anything?

<details>
<summary>Answers</summary>

**Q1** — A view is a stored query that runs on every read, so it's always current and no faster. A materialized view stores the result, so reads are fast and indexable, but it's stale until refreshed. Use a view for reuse, abstraction and access control. Use a materialized view for expensive aggregations (dashboards, reports) that can tolerate staleness.

**Q2** — The planner inlines the view's SQL into the outer query. It's executed exactly as if you'd written the SQL by hand. No result is cached.

**Q3** — A `UNIQUE` index on the materialized view (on columns covering every row). `CONCURRENTLY` builds the new result alongside the old one and swaps them in, so readers aren't blocked during the refresh. A plain `REFRESH` takes an exclusive lock that blocks `SELECT`s.

**Q4** — `IMMUTABLE`: the result depends only on the arguments, forever. `STABLE`: constant within one statement (may read tables). `VOLATILE`: can change at any time or has side effects. Only `IMMUTABLE` functions can be used in index expressions, because the index stores precomputed results. Mislabeling a function as `IMMUTABLE` gives wrong query results.

**Q5** — Good: a `BEFORE UPDATE` trigger that maintains `updated_at`, or an audit-history trigger. Both are cross-cutting rules that must hold for every writer. Bad: business workflows, such as "on order insert, charge the card, send the email and update loyalty points", hidden in chains of triggers. They're invisible to application developers, hard to test, slow every write, and can't call external services safely.

**Q6** — Start from the query patterns. Range-partition by `created_at` (monthly) so time-bounded queries prune to a few partitions, and retention becomes `DROP TABLE` of old partitions instead of huge `DELETE`s. Within each partition, a B-tree on `(user_id, created_at)` serves the main query. Add a GIN index on `payload` only if `@>` queries are frequent enough to justify the write cost and size. Serve the dashboard from a materialized view (or a rollup table updated incrementally) of `date, event_type, count`, refreshed on a schedule. Validate each step with `EXPLAIN (ANALYZE, BUFFERS)` on realistic data volumes.

</details>

---

<!-- nav -->
[← 14 JSONB, Arrays & Search](14-jsonb-arrays-search-extensions.md) · [Index](index.md) · [16 TypeORM Fundamentals →](../../orms/typeorm/16-typeorm-fundamentals.md)
