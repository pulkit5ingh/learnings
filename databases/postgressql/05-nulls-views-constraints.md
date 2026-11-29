# Chapter 5 — NULLs, Conditional Logic, Views & Constraints

Four fundamentals that interviewers love because they catch people out: how `NULL` really behaves, `CASE` and friends, views, and the constraints that let the database protect your data.

Coming from MongoDB: a missing field and `null` are both "nothing" and filters mostly behave intuitively. In SQL, `NULL` means **unknown**, and unknown spreads through every comparison.

---

## Part A — NULL

### 1. Three-valued logic

SQL conditions evaluate to `TRUE`, `FALSE` or **`UNKNOWN`**. Any comparison with `NULL` is `UNKNOWN`:

```sql
SELECT NULL = NULL;     -- NULL (unknown), not true
SELECT NULL <> 1;       -- NULL
SELECT NULL + 10;       -- NULL
```

`WHERE` keeps only rows where the condition is `TRUE`. `UNKNOWN` rows are dropped, just like `FALSE`.

| `AND` | TRUE | FALSE | UNKNOWN |
|---|---|---|---|
| **TRUE** | TRUE | FALSE | UNKNOWN |
| **FALSE** | FALSE | FALSE | FALSE |
| **UNKNOWN** | UNKNOWN | FALSE | UNKNOWN |

`NOT UNKNOWN` is still `UNKNOWN`.

---

### 2. Test for NULL with `IS NULL`

```sql
SELECT count(*) FROM users WHERE age = NULL;      -- 0, always
SELECT count(*) FROM users WHERE age IS NULL;     -- correct
SELECT count(*) FROM users WHERE age IS NOT NULL;
```

---

### 3. The "missing rows" trap

```sql
SELECT count(*) FROM users;                        -- 10000
SELECT count(*) FROM users WHERE country = 'IN';
SELECT count(*) FROM users WHERE country <> 'IN';
```

The last two **don't add up to 10,000**. Users with `country IS NULL` match neither. If you mean "anything except India, including unknown":

```sql
WHERE country IS DISTINCT FROM 'IN'
```

`IS DISTINCT FROM` / `IS NOT DISTINCT FROM` are NULL-safe comparisons: `NULL IS NOT DISTINCT FROM NULL` is `TRUE`.

---

### 4. `NOT IN` with a NULL returns nothing

```sql
-- Users who are nobody's manager
SELECT count(*) FROM users
WHERE id NOT IN (SELECT manager_id FROM users);   -- 0 rows!
```

`manager_id` is `NULL` for most users. `id NOT IN (1, 2, NULL)` means `id <> 1 AND id <> 2 AND id <> NULL`, and the last part is `UNKNOWN`, so the whole condition is never `TRUE`.

```sql
-- Correct
SELECT count(*) FROM users u
WHERE NOT EXISTS (SELECT 1 FROM users m WHERE m.manager_id = u.id);
```

**Rule:** prefer `NOT EXISTS` over `NOT IN (subquery)`.

---

### 5. NULL in aggregates, sorting, grouping and uniqueness

| Situation | Behaviour |
|---|---|
| `COUNT(*)` | Counts rows, including NULLs |
| `COUNT(age)` | Counts **non-NULL** values only |
| `SUM`, `AVG`, `MIN`, `MAX` | Ignore NULLs. `AVG(age)` averages only known ages |
| `SUM` of zero rows | `NULL`, not `0` → `COALESCE(SUM(x), 0)` |
| `GROUP BY country` | All NULLs form **one** group |
| `ORDER BY age` | NULLs sort **last** ascending, **first** descending. Override with `NULLS FIRST` / `NULLS LAST` |
| `DISTINCT` | Treats NULLs as equal (one NULL row) |
| `UNIQUE (email)` | Allows **many** NULLs by default. PostgreSQL 15+: `UNIQUE NULLS NOT DISTINCT` allows only one |

```sql
SELECT count(*), count(age), avg(age) FROM users;
```

---

### 6. `COALESCE` and `NULLIF`

```sql
SELECT name, COALESCE(country, 'unknown') AS country FROM users LIMIT 5;  -- first non-NULL
SELECT COALESCE(SUM(amount), 0) FROM orders WHERE user_id = 9999;          -- 0 instead of NULL
SELECT total / NULLIF(count, 0) FROM ...;                                  -- avoid division by zero
```

More patterns in [Chapter 13 §3–4](13-window-functions-upsert-interview-queries.md).

---

## Part B — Conditional logic

### 7. `CASE`

SQL's `if / else`. It's an **expression**, so it works anywhere a value does: `SELECT`, `WHERE`, `ORDER BY`, `GROUP BY`, inside aggregates.

```sql
SELECT
    id,
    amount,
    CASE
        WHEN amount >= 10000 THEN 'large'
        WHEN amount >= 1000  THEN 'medium'
        ELSE 'small'
    END AS size
FROM orders
LIMIT 10;
```

- Conditions are checked top to bottom, and the first match wins.
- Without `ELSE`, unmatched rows get `NULL`.

Short form for equality checks:

```sql
CASE status WHEN 'PAID' THEN 1 WHEN 'REFUNDED' THEN -1 ELSE 0 END
```

---

### 8. Conditional aggregation — one pass, many counts

```sql
SELECT
    COUNT(*)                                   AS total,
    COUNT(*) FILTER (WHERE status = 'PAID')    AS paid,
    COUNT(*) FILTER (WHERE status = 'PENDING') AS pending,
    SUM(amount) FILTER (WHERE status = 'PAID') AS paid_revenue
FROM orders;
```

`FILTER (WHERE ...)` is PostgreSQL's clean form of `SUM(CASE WHEN ... THEN amount END)`. One table scan instead of four queries. Pivot-style reports are built this way.

---

## Part C — Views (introduction)

### 9. A view is a saved query

```sql
CREATE VIEW paid_orders AS
SELECT id, user_id, amount, created_at
FROM orders
WHERE status = 'PAID';

SELECT user_id, SUM(amount) FROM paid_orders GROUP BY user_id;
```

- Stores **no data**. It runs the underlying query every time, so it's no faster than the SQL inside.
- Good for: reusing a definition, hiding columns (grant access to the view, not the table), and keeping a stable interface while the tables change.

Materialized views (which *do* store data), updatable views and security uses are covered in [Chapter 15](15-views-functions-triggers.md).

---

## Part D — Constraints

Constraints are rules the **database** enforces on every write, from every service, script and migration. Application validation can be skipped. Constraints can't.

### 10. The constraint toolbox

```sql
CREATE TABLE coupons (
    id            BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,   -- PRIMARY KEY = UNIQUE + NOT NULL
    code          VARCHAR(30) NOT NULL,
    discount_pct  INTEGER NOT NULL DEFAULT 10,
    valid_from    DATE NOT NULL,
    valid_until   DATE NOT NULL,
    product_id    BIGINT REFERENCES products(id) ON DELETE CASCADE,  -- FOREIGN KEY

    CONSTRAINT coupons_code_key      UNIQUE (code),
    CONSTRAINT coupons_discount_chk  CHECK (discount_pct BETWEEN 1 AND 90),
    CONSTRAINT coupons_dates_chk     CHECK (valid_until > valid_from)
);
```

| Constraint | Guarantees |
|---|---|
| `NOT NULL` | A value is always present |
| `DEFAULT` | Not a constraint, but supplies a value when none is given |
| `UNIQUE` | No two rows share the value (creates a unique index) |
| `PRIMARY KEY` | `UNIQUE` + `NOT NULL`, one per table |
| `FOREIGN KEY` | The referenced row exists. `ON DELETE` decides what happens when it's deleted ([Chapter 6 §12–14](06-relationships-database-design.md)) |
| `CHECK` | Any boolean rule on the row's own columns |
| `EXCLUDE` | No two rows "conflict" by a custom operator, e.g. overlapping time ranges |

**Name your constraints.** `coupons_discount_chk` in an error message is far easier to debug than `coupons_check1`.

---

### 11. Partial unique constraints

"Email must be unique among **non-deleted** users" (soft delete, [Chapter 7 §9](07-production-schema-design.md)):

```sql
CREATE UNIQUE INDEX users_email_active_key
ON users (email)
WHERE deleted_at IS NULL;
```

---

### 12. Exclusion constraints — no overlapping bookings

```sql
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE room_bookings (
    id       BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    room_id  INTEGER NOT NULL,
    during   TSTZRANGE NOT NULL,
    EXCLUDE USING gist (room_id WITH =, during WITH &&)
);
```

"No two rows with the same `room_id` and overlapping (`&&`) time ranges." Concurrent double-bookings are rejected by the database itself, with no locking code. This is hard to get right in application code.

---

### 13. Generated columns

```sql
ALTER TABLE order_items
ADD COLUMN line_total NUMERIC(12,2)
GENERATED ALWAYS AS (quantity * unit_price) STORED;
```

Always correct, computed on write, and indexable. You can't write to it directly.

---

### 14. Deferrable constraints

Normally each constraint is checked at the end of every statement. `DEFERRABLE INITIALLY DEFERRED` checks at `COMMIT` instead. This is useful when rows reference each other circularly or when swapping two unique values:

```sql
ALTER TABLE users
ADD CONSTRAINT users_manager_fk FOREIGN KEY (manager_id) REFERENCES users(id)
DEFERRABLE INITIALLY DEFERRED;
```

---

### 15. Adding constraints to big existing tables

`ALTER TABLE ... ADD CONSTRAINT ... CHECK (...)` scans the whole table while holding a lock. On a large production table, do it in two steps:

```sql
ALTER TABLE orders ADD CONSTRAINT orders_amount_positive CHECK (amount > 0) NOT VALID;  -- instant, new rows only
ALTER TABLE orders VALIDATE CONSTRAINT orders_amount_positive;                         -- checks old rows, lighter lock
```

Full zero-downtime migration patterns: [Chapter 20](../../orms/typeorm/20-typeorm-migrations-production.md).

---

### 16. Application validation vs constraints

| Layer | Purpose |
|---|---|
| DTO / class-validator | Friendly error messages, fast feedback |
| Database constraint | The **guarantee**: holds under concurrency, bugs, scripts and other services |

Use both. A "check if the email exists, then insert" in application code races under concurrency. `UNIQUE` doesn't.

---

## Chapter 5 challenge

### Q1
Why does `SELECT * FROM users WHERE age <> 30` not return users whose age is `NULL`? Rewrite it to include them.

### Q2
What does this return if any `manager_id` is NULL, and why? Rewrite it safely.

```sql
SELECT * FROM users WHERE id NOT IN (SELECT manager_id FROM users);
```

### Q3
`SELECT COUNT(*), COUNT(age), AVG(age) FROM users;` gives three different "counts". Explain each.

### Q4
In one query, return the number of orders and total revenue for each status (`PAID`, `PENDING`, `CANCELLED`, `REFUNDED`) as **columns**, not rows.

### Q5
Write a constraint so that a product's `price` can never be negative and `stock` can never go below zero. What happens to an `UPDATE products SET stock = stock - 1` when stock is `0`?

### Q6 — Tech Lead
Users can delete their account (soft delete with `deleted_at`). Later, a new user should be able to register with the same email. How do you enforce uniqueness?

<details>
<summary>Answers</summary>

**Q1** — `NULL <> 30` is `UNKNOWN`, and `WHERE` keeps only `TRUE`.

```sql
SELECT * FROM users WHERE age IS DISTINCT FROM 30;
-- or: WHERE age <> 30 OR age IS NULL
```

**Q2** — Zero rows. `id NOT IN (..., NULL)` expands to `... AND id <> NULL`, which is never `TRUE`.

```sql
SELECT * FROM users u
WHERE NOT EXISTS (SELECT 1 FROM users m WHERE m.manager_id = u.id);
-- or filter NULLs: WHERE id NOT IN (SELECT manager_id FROM users WHERE manager_id IS NOT NULL)
```

**Q3** — `COUNT(*)` counts all rows. `COUNT(age)` counts rows where `age` is not NULL. `AVG(age)` is `SUM(age) / COUNT(age)`, so it ignores NULLs (it isn't divided by all users).

**Q4**

```sql
SELECT
    COUNT(*)    FILTER (WHERE status = 'PAID')      AS paid_count,
    SUM(amount) FILTER (WHERE status = 'PAID')      AS paid_revenue,
    COUNT(*)    FILTER (WHERE status = 'PENDING')   AS pending_count,
    SUM(amount) FILTER (WHERE status = 'PENDING')   AS pending_revenue,
    COUNT(*)    FILTER (WHERE status = 'CANCELLED') AS cancelled_count,
    COUNT(*)    FILTER (WHERE status = 'REFUNDED')  AS refunded_count
FROM orders;
```

**Q5**

```sql
ALTER TABLE products
    ADD CONSTRAINT products_price_chk CHECK (price >= 0),
    ADD CONSTRAINT products_stock_chk CHECK (stock >= 0);
```

(The sample schema already has both.) The `UPDATE` fails with a `check constraint violation` error and changes nothing. In application code, the safer pattern is `UPDATE ... SET stock = stock - 1 WHERE id = $1 AND stock >= 1` and checking the affected row count ([Chapter 8 §13](08-transactions-acid-mvcc.md)).

**Q6** — A partial unique index on active rows only:

```sql
CREATE UNIQUE INDEX users_email_active_key ON users (email) WHERE deleted_at IS NULL;
```

A plain `UNIQUE (email)` would block re-registration. Uniqueness enforced only in application code would race.

</details>

---

<!-- nav -->
[← 04 Aggregations & CTEs](04-aggregations-groupby-having-subqueries-ctes.md) · [Index](index.md) · [06 Relationships & Database Design →](06-relationships-database-design.md)
