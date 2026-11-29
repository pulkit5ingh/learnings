# Chapter 3 — SQL JOINs

The biggest conceptual jump from MongoDB. In MongoDB, related data is usually **embedded** and `$lookup` is the exception. In PostgreSQL, related data lives in **separate tables** and JOINs are how you put it back together, in almost every query you write.

Every query here runs against the sample database ([docker-setup.md](docker-setup.md)).

---

## 1. Why JOINs exist

```text
users                         orders
-----                         ------
id | name                     id  | user_id | amount
1  | Asha                     101 | 1       | 500
2  | Ben                      102 | 1       | 800
3  | Chen                     103 | 2       | 300
```

`orders.user_id` is a **foreign key** pointing at `users.id`. Each fact (a user's name) is stored once. A JOIN combines the two tables at query time, matching rows by `orders.user_id = users.id`.

MongoDB equivalent:

```javascript
db.orders.aggregate([
  { $lookup: { from: "users", localField: "user_id", foreignField: "_id", as: "user" } },
  { $unwind: "$user" }
]);
```

---

## 2. INNER JOIN — only matching rows

```sql
SELECT o.id, o.amount, u.name
FROM orders o
INNER JOIN users u ON u.id = o.user_id;
```

- `o` and `u` are **table aliases**. Always use them once there's more than one table.
- `ON` is the matching condition.
- `JOIN` on its own means `INNER JOIN`.

Result: one row per order **that has a matching user**. Users with no orders don't appear at all.

```text
users ∩ orders  →  only rows where the ON condition matched on both sides
```

---

## 3. LEFT JOIN — keep every row from the left table

```sql
SELECT u.id, u.name, o.id AS order_id, o.amount
FROM users u
LEFT JOIN orders o ON o.user_id = u.id;
```

Every user appears. Users without orders appear **once**, with `NULL` in every `orders` column:

```text
id | name | order_id | amount
1  | Asha | 101      | 500
1  | Asha | 102      | 800
2  | Ben  | 103      | 300
3  | Chen | NULL     | NULL     ← no orders
```

This is the closest equivalent to `$lookup`, which also keeps documents that have no matches (with an empty array).

---

## 4. The anti-join — rows with **no** match

"Users who never placed an order" is one of the most common interview questions.

```sql
-- Option 1: LEFT JOIN + IS NULL
SELECT u.id, u.name
FROM users u
LEFT JOIN orders o ON o.user_id = u.id
WHERE o.id IS NULL;

-- Option 2: NOT EXISTS (usually the clearest, and NULL-safe)
SELECT u.id, u.name
FROM users u
WHERE NOT EXISTS (
    SELECT 1 FROM orders o WHERE o.user_id = u.id
);
```

On the sample database both return **2,000** users. PostgreSQL usually plans both as the same *Hash Anti Join*.

Avoid `NOT IN` for this:

```sql
-- Dangerous if the subquery can return NULL
SELECT * FROM users WHERE id NOT IN (SELECT manager_id FROM users);
```

If any `manager_id` is `NULL`, `NOT IN` returns **zero rows**, because `x NOT IN (..., NULL)` is never true. [Chapter 5](05-nulls-views-constraints.md) explains why.

---

## 5. The WHERE vs ON trap with LEFT JOIN

"All users, with their PAID orders if they have any":

```sql
-- WRONG: filtering the right table in WHERE turns the LEFT JOIN into an INNER JOIN
SELECT u.id, o.id AS order_id
FROM users u
LEFT JOIN orders o ON o.user_id = u.id
WHERE o.status = 'PAID';
```

Users without orders have `o.status = NULL`, and `NULL = 'PAID'` isn't true, so they get filtered out.

```sql
-- RIGHT: put conditions on the right table in the ON clause
SELECT u.id, o.id AS order_id
FROM users u
LEFT JOIN orders o
       ON o.user_id = u.id
      AND o.status = 'PAID';
```

| Condition goes in | Effect with LEFT JOIN |
|---|---|
| `ON` | Decides **which right-side rows match**. Left rows are always kept |
| `WHERE` | Filters the **final result**. Can remove left rows |

---

## 6. RIGHT JOIN and FULL OUTER JOIN

`RIGHT JOIN` is a `LEFT JOIN` with the tables swapped. Most teams just write `LEFT JOIN` and put the "keep everything" table first.

`FULL OUTER JOIN` keeps unmatched rows from **both** sides:

```sql
-- Reconciliation: orders with no payment AND payments with no order
SELECT o.id AS order_id, p.id AS payment_id
FROM orders o
FULL OUTER JOIN payments p ON p.order_id = o.id
WHERE o.id IS NULL OR p.id IS NULL;
```

Typical uses: reconciliation reports, comparing two data sources, finding drift between a table and its copy.

---

## 7. Joining more than two tables

"Each order line with the customer name and product name":

```sql
SELECT
    o.id        AS order_id,
    u.name      AS customer,
    p.name      AS product,
    oi.quantity,
    oi.unit_price
FROM orders o
JOIN users u        ON u.id = o.user_id
JOIN order_items oi ON oi.order_id = o.id
JOIN products p     ON p.id = oi.product_id
WHERE o.id = 101;
```

Read it as a chain: `orders → users`, `orders → order_items → products`. Each `JOIN` adds one table and one `ON` condition.

---

## 8. Row multiplication — the most common JOIN bug

Joining a one-to-many relationship **repeats** the "one" side:

```text
1 order with 3 order_items  →  JOIN  →  3 rows, each with the order's amount
```

So this is wrong:

```sql
-- WRONG: o.amount is counted once per order item
SELECT u.id, SUM(o.amount) AS total_spent
FROM users u
JOIN orders o       ON o.user_id = u.id
JOIN order_items oi ON oi.order_id = o.id
GROUP BY u.id;
```

Fixes:

```sql
-- 1. Don't join tables you don't need
SELECT o.user_id, SUM(o.amount) AS total_spent
FROM orders o
GROUP BY o.user_id;

-- 2. Aggregate the many-side first, then join (CTEs: Chapter 4)
WITH item_counts AS (
    SELECT order_id, SUM(quantity) AS items
    FROM order_items
    GROUP BY order_id
)
SELECT o.user_id, SUM(o.amount) AS total_spent, SUM(ic.items) AS total_items
FROM orders o
JOIN item_counts ic ON ic.order_id = o.id
GROUP BY o.user_id;
```

**Rule:** before adding a JOIN, ask "is this one-to-one or one-to-many from the row I'm counting?" If it's one-to-many, the row count multiplies.

---

## 9. SELF JOIN — a table joined to itself

`users.manager_id` points to another row in `users`:

```sql
SELECT
    e.name AS employee,
    m.name AS manager
FROM users e
LEFT JOIN users m ON m.id = e.manager_id
WHERE e.id BETWEEN 11 AND 20;
```

Same table, two aliases, two roles. Other uses: comparing rows in the same table ("orders placed by the same user within 1 minute"), hierarchies (for deep trees, use a recursive CTE).

---

## 10. CROSS JOIN — every combination

```sql
SELECT r.region, s.status
FROM (VALUES ('IN'), ('US')) AS r(region)
CROSS JOIN (VALUES ('PAID'), ('PENDING')) AS s(status);
```

4 rows: every region × every status. Useful for generating report grids ("every day × every category, even with zero sales") that you then `LEFT JOIN` real data onto. Dangerous by accident: `1,000 × 100,000 = 100,000,000` rows.

---

## 11. `USING` and natural joins

When both columns have the same name:

```sql
SELECT * FROM order_items JOIN orders USING (id);   -- careful: matches order_items.id = orders.id!
```

`USING (col)` is shorthand for `ON a.col = b.col`. Here that's a bug, because the relationship is `order_items.order_id = orders.id`. **Avoid `NATURAL JOIN`**: it silently joins on *every* same-named column (`id`, `created_at`, …).

---

## 12. Combining result sets: UNION, INTERSECT, EXCEPT

JOINs combine tables **side by side** (more columns). Set operations stack results **on top of each other** (more rows). Both queries must return the same number and types of columns.

```sql
-- Everyone we should email: active users + users with a pending order
SELECT id FROM users WHERE is_active
UNION
SELECT user_id FROM orders WHERE status = 'PENDING';
```

| Operator | Returns |
|---|---|
| `UNION` | Rows in either query, **duplicates removed** (needs a sort or hash) |
| `UNION ALL` | Rows in either query, duplicates kept. Faster, so prefer it when duplicates are impossible or fine |
| `INTERSECT` | Rows in both |
| `EXCEPT` | Rows in the first but not the second (another way to write an anti-join) |

---

## 13. LATERAL — a JOIN that can see the outer row

"Each user's 3 most recent orders":

```sql
SELECT u.id, u.name, recent.id AS order_id, recent.created_at
FROM users u
CROSS JOIN LATERAL (
    SELECT o.id, o.created_at
    FROM orders o
    WHERE o.user_id = u.id          -- references the outer row
    ORDER BY o.created_at DESC
    LIMIT 3
) AS recent
WHERE u.id <= 5;
```

A normal subquery in `FROM` can't reference `u`. `LATERAL` runs the subquery once per outer row, like a `for` loop. Use `LEFT JOIN LATERAL (...) ON true` to keep users with no orders. The same problem can also be solved with window functions ([Chapter 13 §15](13-window-functions-upsert-interview-queries.md)).

---

## 14. How PostgreSQL executes a JOIN (preview)

You write *what* to join. The planner picks *how*:

| Algorithm | Good when |
|---|---|
| Nested Loop | One side is small and the other has an index on the join column |
| Hash Join | Large equality joins with no useful index |
| Merge Join | Both sides already sorted on the join key |

Two practical rules for now:

1. **Index foreign-key columns** you join on. PostgreSQL indexes primary keys automatically, **not** `orders.user_id`.
2. **Filter early.** Joining 10 rows to an index is fast. Joining 10 million rows to 100 million is not.

Covered in depth in [Chapter 11](11-explain-analyze-query-optimization.md).

---

## 15. MongoDB → SQL cheat sheet

| MongoDB | PostgreSQL |
|---|---|
| `$lookup` + `$unwind` | `INNER JOIN` |
| `$lookup` (keep docs without matches) | `LEFT JOIN` |
| `$lookup` then `$match: { joined: { $size: 0 } }` | `LEFT JOIN ... WHERE right.id IS NULL` / `NOT EXISTS` |
| `$lookup` with `pipeline` + `$limit` | `JOIN LATERAL (... LIMIT n)` |
| `$unionWith` | `UNION ALL` |
| `$graphLookup` | Recursive CTE |

---

## Chapter 3 challenge

Run these against the sample database.

### Q1
List the 10 most recent orders with the customer's name and email.

### Q2
Find all users who have **never** placed an order. Write it two ways and compare the counts.

### Q3
List **every** user with the number of PAID orders they have, including users with zero.

### Q4
For order `1`, list each product name, quantity, unit price and line total (`quantity * unit_price`).

### Q5
Find orders that have **no** successful payment.

### Q6 — Tech Lead
This query reports total spending per user, but the numbers are too high. Why? Fix it.

```sql
SELECT u.id, SUM(o.amount) AS total
FROM users u
JOIN orders o ON o.user_id = u.id
JOIN order_items oi ON oi.order_id = o.id
GROUP BY u.id;
```

<details>
<summary>Answers</summary>

**Q1**

```sql
SELECT o.id, o.created_at, o.amount, u.name, u.email
FROM orders o
JOIN users u ON u.id = o.user_id
ORDER BY o.created_at DESC
LIMIT 10;
```

**Q2**

```sql
SELECT u.id FROM users u
LEFT JOIN orders o ON o.user_id = u.id
WHERE o.id IS NULL;

SELECT u.id FROM users u
WHERE NOT EXISTS (SELECT 1 FROM orders o WHERE o.user_id = u.id);
```

Both return 2,000 rows.

**Q3** — the `status` filter must go in `ON`, and count a right-side column so users with no match count as 0:

```sql
SELECT u.id, u.name, COUNT(o.id) AS paid_orders
FROM users u
LEFT JOIN orders o ON o.user_id = u.id AND o.status = 'PAID'
GROUP BY u.id, u.name
ORDER BY paid_orders DESC;
```

`COUNT(*)` would return 1 for users with no orders, because the NULL-filled row still counts.

**Q4**

```sql
SELECT p.name, oi.quantity, oi.unit_price, oi.quantity * oi.unit_price AS line_total
FROM order_items oi
JOIN products p ON p.id = oi.product_id
WHERE oi.order_id = 1;
```

**Q5**

```sql
SELECT o.id, o.status
FROM orders o
WHERE NOT EXISTS (
    SELECT 1 FROM payments p
    WHERE p.order_id = o.id AND p.status = 'SUCCESS'
);
```

**Q6** — Row multiplication: each order is repeated once per order item, so `o.amount` is summed several times. Remove the unnecessary join:

```sql
SELECT o.user_id, SUM(o.amount) AS total
FROM orders o
GROUP BY o.user_id;
```

If item data is also needed, aggregate `order_items` per order in a CTE first, then join (§8).

</details>

---

<!-- nav -->
[← 02 Tables, Data Types & CRUD](02-tables-datatypes-crud.md) · [Index](index.md) · [04 Aggregations & CTEs →](04-aggregations-groupby-having-subqueries-ctes.md)
