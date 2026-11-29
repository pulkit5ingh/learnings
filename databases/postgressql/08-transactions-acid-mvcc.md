# Chapter 8 — Transactions, ACID, Concurrency & MVCC

One of the most important chapters for a Tech Lead interview.

If asked "Why PostgreSQL over MongoDB?", a strong answer often includes:

> PostgreSQL provides strong relational integrity and mature transactional/concurrency capabilities, which are particularly useful when multiple related records must change atomically.

Everything mapped to MongoDB transaction concepts already known.

---

## 1. What is a transaction?

A group of database operations treated as **one logical unit of work**.

Classic example — money transfer:

```text
Account A: ₹10,000
Account B: ₹5,000
```

Transfer ₹2,000: `A → -₹2,000`, `B → +₹2,000`. Both operations must succeed — we don't want money to disappear (`A → ₹8,000, B → ₹5,000`) or be created (`A → ₹10,000, B → ₹7,000`).

```text
Debit A + Credit B = ONE TRANSACTION
```

---

## 2. PostgreSQL transaction syntax

```sql
BEGIN;

UPDATE accounts
SET balance = balance - 2000
WHERE id = 1;

UPDATE accounts
SET balance = balance + 2000
WHERE id = 2;

COMMIT;
```

`COMMIT` makes changes permanent if everything succeeds. `ROLLBACK;` undoes the transaction if something fails.

---

## 3. MongoDB comparison

```javascript
const session = await mongoose.startSession();
session.startTransaction();

try {
    await Account.updateOne({ _id: accountA }, { $inc: { balance: -2000 } }, { session });
    await Account.updateOne({ _id: accountB }, { $inc: { balance: 2000 } }, { session });
    await session.commitTransaction();
} catch (error) {
    await session.abortTransaction();
}
```

Conceptually very similar to the PostgreSQL `BEGIN ... COMMIT` block above.

---

## 4. ACID

```text
A → Atomicity
C → Consistency
I → Isolation
D → Durability
```

Classic interview questions.

---

## 5. Atomicity

Either the entire transaction happens, or none of it happens.

```text
Transfer ₹2,000
Debit A → Success
Credit B → FAIL
```

Atomicity says `ROLLBACK` — so `A` and `B` return to their original balances. No partial transaction.

---

## 6. Consistency

A transaction must take the database from one valid state to another valid state while respecting defined constraints/invariants — e.g. `accounts.balance >= 0`, or `orders.user_id` must reference `users.id`.

PostgreSQL constraints enforce this: `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, `NOT NULL`, `CHECK`.

```sql
CREATE TABLE accounts (
    id UUID PRIMARY KEY,
    balance NUMERIC(12,2)
        CHECK (balance >= 0)
);
```

`UPDATE accounts SET balance = -100 WHERE id = '...';` will now fail.

---

## 7. Isolation

Two simultaneous requests updating the same account, without proper concurrency control, can produce incorrect results. Isolation defines how much one transaction can see/interact with another concurrent transaction. PostgreSQL provides multiple isolation levels (§17–20).

---

## 8. Durability

After `COMMIT;`, the database promises committed changes survive failures.

```text
Transaction → COMMIT → Database crash → Database recovery → Committed data remains
```

One reason databases use mechanisms such as **WAL — Write-Ahead Logging**.

---

## 9. Classic interview question

> What happens if the server crashes after COMMIT?

PostgreSQL uses Write-Ahead Logging (WAL) so committed changes can be recovered after a crash. (WAL, replication and recovery: [Chapter 22 §12](22-roles-permissions-tooling.md), [Chapter 23](23-scaling-database-architecture.md), [Chapter 24](24-production-postgresql-typeorm.md).)

---

## 10. Real-world payment transaction

```text
orders
------
id
status
total_amount

payments
--------
id
order_id
amount
status
```

```sql
BEGIN;

INSERT INTO payments (order_id, amount, status)
VALUES ('order-123', 1000, 'SUCCESS');

UPDATE orders
SET status = 'PAID'
WHERE id = 'order-123';

UPDATE inventory
SET stock = stock - 1
WHERE product_id = 'product-123';

COMMIT;
```

If the inventory update fails, `ROLLBACK;` undoes all the prior changes in that transaction too.

---

## 11. Tech Lead trap — keep transactions short

Transactions should generally be kept as short as practical. Don't wrap external calls inside a DB transaction:

```text
BEGIN
  → Database operation
  → Call Stripe
  → Wait 5 seconds
  → Call another API
  → Send email
  → Database operation
COMMIT
```

This keeps database resources/locks held far too long. Instead:

```text
Payment provider → Payment result → Short DB transaction → Update database
```

Coordinating external APIs with database transactions is a common system-design interview topic.

---

## 12. Lost Update Problem

```text
balance = ₹10,000
```

Request A reads ₹10,000, Request B also reads ₹10,000. A calculates `10,000 - 2,000 = 8,000`, B calculates `10,000 - 3,000 = 7,000`. A writes 8,000, then B writes 7,000. Final balance: ₹7,000 — but expected `10,000 - 2,000 - 3,000 = ₹5,000`.

This is a **lost update**.

---

## 13. Simple solution: atomic UPDATE

Instead of `SELECT balance → calculate in Node.js → UPDATE balance`, do the calculation inside the database:

```sql
UPDATE accounts
SET balance = balance - 2000
WHERE id = 'account-1'
  AND balance >= 2000;
```

Then check affected rows in the application:

- `affected rows = 1` → success
- `affected rows = 0` → insufficient balance or account doesn't exist

An excellent production pattern.

---

## 14. Row-level locking

```sql
SELECT *
FROM accounts
WHERE id = 'account-1'
FOR UPDATE;
```

Locks this row for update within the current transaction.

```sql
BEGIN;

SELECT balance
FROM accounts
WHERE id = 'account-1'
FOR UPDATE;

UPDATE accounts
SET balance = balance - 2000
WHERE id = 'account-1';

COMMIT;
```

Another transaction trying to update the same row may have to wait.

---

## 15. `FOR UPDATE` mental model

```text
Transaction A
SELECT ... FOR UPDATE → 🔒 Row locked → UPDATE → COMMIT → 🔓 Unlock

Transaction B
UPDATE same row → waits → Transaction A commits → B continues
```

This is **pessimistic locking**.

---

## 16. Optimistic vs Pessimistic locking

**Pessimistic**: assume someone else might modify this row, so lock it (`SELECT ... FOR UPDATE`).

**Optimistic**: assume conflicts are uncommon; store a version.

```text
id
balance
version
```

Read: `balance = 10000, version = 5`. Then:

```sql
UPDATE accounts
SET balance = 8000, version = 6
WHERE id = 'account-1'
  AND version = 5;
```

If another transaction already bumped `version` to `6`, this update affects `0 rows` — the application detects the conflict.

---

## 17. Isolation levels

PostgreSQL: `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE`. It also recognizes `READ UNCOMMITTED`, but treats it effectively as `READ COMMITTED`. The important three for interviews: `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE`. How PostgreSQL implements them (snapshots and row versions) is explained in §26.

---

## 18. READ COMMITTED

PostgreSQL's default isolation level. A transaction sees data committed before each statement begins.

Transaction A reads `balance = 10000`. Transaction B updates to `8000` and commits. A executes another query — under READ COMMITTED, A can now see the newly committed value. Different statements within the same transaction can see different committed states.

---

## 19. REPEATABLE READ

Provides a consistent snapshot for the whole transaction.

```text
BEGIN → Snapshot created → Query 1 → Query 2 → same transaction snapshot
```

Other committed changes generally aren't visible to subsequent statements in that transaction. PostgreSQL's implementation is stronger than the minimum SQL standard requirement.

---

## 20. SERIALIZABLE

The strongest isolation level — attempts to make concurrent transactions behave as if executed serially. Cost: transactions can fail with serialization errors, so the application must be prepared to retry. An important production concept.

---

## 21. Interview question

> What's the difference between pessimistic and optimistic locking?

> Pessimistic locking assumes conflicts are likely and locks the relevant database row, for example with `SELECT ... FOR UPDATE`. Optimistic locking doesn't hold a database lock during the read; instead, it detects conflicts using a version or timestamp during the update. Pessimistic locking is useful for high-contention critical resources, while optimistic locking is useful when conflicts are relatively uncommon.

---

## 22. TypeORM transactions

```typescript
await dataSource.transaction(async manager => {
  const payment = manager.create(Payment, {
    orderId,
    amount,
    status: 'SUCCESS',
  });

  await manager.save(payment);

  await manager.update(
    Order,
    { id: orderId },
    { status: 'PAID' },
  );
});
```

```text
dataSource.transaction() → BEGIN → INSERT payment → UPDATE order → COMMIT
```

An exception triggers `ROLLBACK`.

---

## 23. Very important TypeORM rule

Inside a transaction, use the transaction's `manager`.

Correct:

```typescript
await dataSource.transaction(async manager => {
  await manager.save(payment);
  await manager.update(Order, { id: orderId }, { status: 'PAID' });
});
```

Don't use a globally injected repository inside the transaction:

```typescript
await dataSource.transaction(async manager => {
  await paymentRepository.save(payment); // ⚠️
});
```

That repository may use a different connection/context and may not participate in the transaction as intended. Interviewers love this question.

---

## 24. TypeORM pessimistic locking

```typescript
const account = await manager
  .getRepository(Account)
  .createQueryBuilder('account')
  .setLock('pessimistic_write')
  .where('account.id = :id', { id: accountId })
  .getOne();
```

Conceptually:

```sql
SELECT *
FROM accounts
WHERE id = $1
FOR UPDATE;
```

---

## 25. Tech Lead scenario

`Product stock = 1`. Two users click Buy simultaneously. Neither `stock = -1` nor two successful orders for one item is allowed.

```sql
UPDATE products
SET stock = stock - 1
WHERE id = 'product-1'
  AND stock > 0;
```

Then check `affectedRows === 1`. Better than `SELECT stock → Node.js checks stock → UPDATE stock`, which has a race condition.

---

## 26. Under the hood: MVCC

How does PostgreSQL give each transaction its own consistent view without locking readers? **MVCC: Multi-Version Concurrency Control.**

An `UPDATE` never overwrites a row in place. It writes a **new row version** (a *tuple*) and marks the old one as expired:

```text
UPDATE users SET name = 'Pulkit' WHERE id = 1;

tuple v1: (1, 'John')    xmin = 100, xmax = 205   ← expired by transaction 205
tuple v2: (1, 'Pulkit')  xmin = 205, xmax = —     ← created by transaction 205
```

- `xmin`: the transaction that created the version.
- `xmax`: the transaction that deleted or replaced it.

Every transaction (or statement, under `READ COMMITTED`) takes a **snapshot**: the list of transactions that had committed when it started. A tuple is visible if its creator committed before the snapshot and it wasn't expired by a transaction visible in that snapshot.

You can see the hidden columns yourself:

```sql
SELECT xmin, xmax, id, name FROM users WHERE id = 1;
```

What this explains:

| Behaviour | Why |
|---|---|
| Readers don't block writers, and writers don't block readers | A reader just picks the version visible in its snapshot |
| `READ COMMITTED` sees new data per statement | A new snapshot is taken for each statement (§18) |
| `REPEATABLE READ` sees a frozen view | One snapshot for the whole transaction (§19) |
| `ROLLBACK` is instant | The new tuples are just never marked committed |
| Writers still block writers | Two transactions updating the **same** row must queue, since only one can create the next version ([Chapter 9](09-advanced-concurrency-locking.md)) |

---

## 27. The cost of MVCC: dead tuples and VACUUM

Old versions don't disappear on their own. Once no running transaction can still see them, they become **dead tuples**, which take up space in the table and its indexes.

```text
UPDATE a row 1,000 times  →  1 live tuple + up to 999 dead tuples
DELETE 1M rows            →  1M dead tuples; the table file doesn't shrink yet
```

**VACUUM** reclaims dead tuples so the space can be reused. **Autovacuum** runs it automatically in the background, based on how many rows changed.

```sql
-- How many dead tuples, and when was the table last vacuumed?
SELECT relname, n_live_tup, n_dead_tup, last_autovacuum, last_autoanalyze
FROM pg_stat_user_tables
ORDER BY n_dead_tup DESC;
```

| Command | Does |
|---|---|
| `VACUUM orders;` | Marks dead-tuple space reusable and updates the visibility map. Doesn't block reads or writes |
| `VACUUM ANALYZE orders;` | The same, plus refreshes planner statistics |
| `VACUUM FULL orders;` | Rewrites the table to shrink the file. **Takes an exclusive lock**, so avoid it on busy production tables |

When cleanup can't keep up, the table and indexes **bloat**: queries read more pages to find the same live rows. Bloat in production is covered in [Chapter 24 §30](24-production-postgresql-typeorm.md).

VACUUM also prevents **transaction ID wraparound**. Transaction IDs are 32-bit, and old tuples must be "frozen" before the counter wraps. Never disable autovacuum.

---

## 28. Why long transactions hurt everyone

VACUUM can only remove a dead tuple once **no** open transaction might still need it. One forgotten transaction holds back cleanup for the **whole database**:

```text
09:00  BEGIN; SELECT ...;     -- a script or psql session left open ("idle in transaction")
09:00–17:00                   -- millions of updates elsewhere; none of the dead tuples can be removed
```

Symptoms: growing bloat, slower queries, and autovacuum running constantly without making progress.

```sql
-- Find long-running and idle-in-transaction sessions
SELECT pid, state, now() - xact_start AS xact_age, left(query, 60) AS query
FROM pg_stat_activity
WHERE xact_start IS NOT NULL
ORDER BY xact_age DESC;
```

Safeguards:

```sql
ALTER DATABASE mydb SET idle_in_transaction_session_timeout = '60s';
ALTER DATABASE mydb SET statement_timeout = '30s';   -- per-app value, tune carefully
```

This is the deeper reason behind §11's rule ("keep transactions short"): long transactions hold locks **and** block cleanup.

---

## Interview checkpoint

### Q1
Explain ACID in your own words.

### Q2
Why is this potentially unsafe under concurrent load?

```typescript
const account = await accountRepo.findOneBy({ id });

if (account.balance >= 1000) {
  account.balance -= 1000;
  await accountRepo.save(account);
}
```

### Q3
What does this do?

```sql
SELECT *
FROM accounts
WHERE id = '123'
FOR UPDATE;
```

### Q4
Difference between optimistic locking and pessimistic locking?

### Q5
In a TypeORM transaction, why use `manager.save(...)` instead of a globally injected repository?


### Q6
What is MVCC? Why can a long-running "idle in transaction" session make the whole database slower?

<details>
<summary>Answers</summary>

**Q1** — **Atomicity:** all statements in the transaction happen, or none do. **Consistency:** a transaction moves the database from one valid state to another, and constraints are never left violated. **Isolation:** concurrent transactions don't see each other's half-finished work (to the degree the isolation level promises). **Durability:** once `COMMIT` returns, the change survives a crash, because it's in the WAL on disk.

**Q2** — Read → check in Node.js → write is a race. Two requests both read `balance = 1500`, both pass the check, and both save `500`: a lost update, or the balance can go negative. Fixes: an atomic `UPDATE accounts SET balance = balance - 1000 WHERE id = $1 AND balance >= 1000` with an affected-rows check, a `SELECT ... FOR UPDATE` inside a transaction, or optimistic locking with a `version` column.

**Q3** — Inside a transaction, it reads account `123` and takes a **row lock**. Other transactions that try to `UPDATE`, `DELETE` or `SELECT ... FOR UPDATE` that row wait until this transaction commits or rolls back. Plain `SELECT`s still read it (MVCC). Outside an explicit transaction the lock is released immediately, which makes it useless.

**Q4** — Pessimistic: lock first (`FOR UPDATE`), others wait. Best for high contention. Optimistic: no lock. Detect the conflict at write time with `WHERE version = $old`, and retry or fail if 0 rows changed. Best when conflicts are rare.

**Q5** — The injected repository uses a **different connection** from the pool, so its writes happen outside the transaction: they aren't rolled back on failure and don't see the transaction's uncommitted rows. `manager` (or `queryRunner.manager`) is bound to the transaction's connection.

**Q6** — MVCC means updates create new row versions, and each transaction reads from a snapshot. VACUUM can only remove old versions once no open transaction might still need them. A session left "idle in transaction" pins its snapshot, so dead tuples pile up across **all** tables. That causes bloat, slower scans and autovacuum running constantly without progress. Mitigate with `idle_in_transaction_session_timeout` and short transactions.

</details>

---

<!-- nav -->
[← 07 Production Schema Design](07-production-schema-design.md) · [Index](index.md) · [09 Concurrency & Locking →](09-advanced-concurrency-locking.md)
