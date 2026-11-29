# Chapter 1 — Introduction & the MongoDB → PostgreSQL Mental Model

Learning PostgreSQL by mapping everything back to MongoDB knowledge, aimed at Senior Backend / Tech Lead interview depth: database design, transactions, indexes, locking, query optimization, concurrency, migrations, TypeORM and production patterns.

> Full chapter list: [index.md](index.md). Hands-on setup with a sample database: [docker-setup.md](docker-setup.md).

---

## Part A — Why relational databases?

### What is a relational database?

A relational database stores data in **tables** (relations) made of **rows** and **columns**. Tables are linked by **keys**: a primary key identifies a row, and a foreign key in another table points to it. SQL is the language for defining, querying and changing that data.

### What an RDBMS gives you

| Benefit | What it means in practice |
|---|---|
| Enforced structure | Every row in `orders` has the same columns with the same types, so you can't save `"amount": "abc"` by accident |
| Data integrity | `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, `NOT NULL` and `CHECK` constraints are enforced by the database, not by hoping every service validates correctly |
| Relationships | JOINs combine related tables in one query |
| ACID transactions | Several changes succeed or fail together: debit one account, credit another |
| Powerful querying | Aggregations, subqueries, window functions and CTEs, all in declarative SQL |
| Concurrency | Many users read and write at the same time with well-defined isolation guarantees |
| Mature tooling | Backups, replication, point-in-time recovery, monitoring, decades of operational knowledge |

### Limitations

| Limitation | Notes |
|---|---|
| Schema changes need planning | Adding a `NOT NULL` column to a 100M-row table needs a migration strategy (see [Chapter 20](../../orms/typeorm/20-typeorm-migrations-production.md)) |
| Writes scale vertically first | One primary handles writes. Read replicas scale reads. Sharding writes is hard (see [Chapter 23](23-scaling-database-architecture.md)) |
| JOIN-heavy queries need care | Correct indexes and query shape matter as data grows |
| Highly variable document shapes fit less naturally | JSONB helps, but it isn't a reason to stop modelling (see [Chapter 14](14-jsonb-arrays-search-extensions.md)) |

### PostgreSQL vs other relational databases

| | PostgreSQL | MySQL | SQL Server / Oracle |
|---|---|---|---|
| Licence | Open source (PostgreSQL licence) | Open source (GPL) + commercial | Commercial |
| Standards compliance | Very high | Good | High |
| Data types | Rich: `JSONB`, arrays, ranges, `UUID`, enums, custom types | Fewer; JSON (not binary-indexed like JSONB) | Rich, vendor-specific |
| Extensions | `pg_trgm`, `PostGIS`, `pgvector`, `pg_stat_statements`, … | Limited | Vendor features |
| Concurrency model | MVCC (readers don't block writers) | MVCC (InnoDB) | Locking + snapshot options |
| Typical choice when | You want correctness, advanced SQL and flexible types | Simple, read-heavy web workloads | Enterprise ecosystems |

### PostgreSQL vs NoSQL (MongoDB)

| | PostgreSQL | MongoDB |
|---|---|---|
| Data model | Tables + relations | Documents in collections |
| Schema | Enforced by the database | Flexible (optionally validated) |
| Relationships | First-class: FKs + JOINs | Embedding or manual references + `$lookup` |
| Transactions | Core feature since day one | Multi-document transactions since 4.0, with more caveats |
| Flexible fields | `JSONB` column | Native |
| Horizontal write scaling | Harder (partitioning, Citus, app-level sharding) | Built-in sharding |

**Rule of thumb:** if your data is relational (users → orders → items → payments) and correctness matters (money, inventory), PostgreSQL is the default. Use JSONB inside PostgreSQL for the genuinely flexible parts rather than choosing a document database for the whole system.

---

## Part B — MongoDB → PostgreSQL mental model


The most important chapter for anyone coming from MongoDB.

> Think of PostgreSQL as a strongly structured relational database where relationships are first-class citizens.

### 1. MongoDB vs PostgreSQL

MongoDB:

```javascript
{
  _id: ObjectId("..."),
  name: "Pulkit",
  email: "pulkit@example.com",
  age: 28
}
```

```text
Database
 └── Collection
      ├── Document
      ├── Document
      └── Document
```

PostgreSQL:

```sql
CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100),
    email VARCHAR(255),
    age INTEGER
);
```

```text
Database
 └── Schema
      └── Table
           ├── Row
           ├── Row
           └── Row
```

#### Mapping table

| MongoDB | PostgreSQL |
|---|---|
| Database | Database |
| Collection | Table |
| Document | Row |
| Field | Column |
| `_id` | Primary Key |
| ObjectId | Usually UUID / BIGINT |
| Embedded document | JSON/JSONB or separate table |
| Reference | Foreign Key |
| Aggregation Pipeline | SQL |
| `$match` | `WHERE` |
| `$group` | `GROUP BY` |
| `$lookup` | `JOIN` |
| `$sort` | `ORDER BY` |
| `$limit` | `LIMIT` |
| `$skip` | `OFFSET` |
| Index | Index |
| Transaction | Transaction |

### 2. The biggest difference

MongoDB allows flexible documents per collection — different documents can have different shapes. PostgreSQL expects the table structure to be defined up front and every row follows that schema. This gives PostgreSQL something MongoDB doesn't emphasize as strongly:

> Data integrity enforced by the database itself.

### 3. Primary Key

MongoDB: `_id: ObjectId(...)`

PostgreSQL:

```sql
id BIGSERIAL PRIMARY KEY
```

or, increasingly:

```sql
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) NOT NULL,
    email VARCHAR(255) NOT NULL
);
```

### 4. `NOT NULL`

MongoDB lets you omit a field entirely. PostgreSQL can enforce its presence:

```sql
email VARCHAR(255) NOT NULL
```

**Interview framing** — "Where should validation happen?"

> Application-level validation provides good user experience, but critical data integrity should also be enforced at the database level using constraints such as `NOT NULL`, `UNIQUE`, `CHECK`, `FOREIGN KEY`, and primary keys.

### 5. UNIQUE

MongoDB:

```javascript
db.users.createIndex({ email: 1 }, { unique: true })
```

PostgreSQL:

```sql
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email VARCHAR(255) UNIQUE NOT NULL
);
```

A second insert with the same email fails due to the unique constraint.

### 6. Foreign Keys — very important

MongoDB doesn't inherently require a reference field (e.g. `userId`) to point to an existing document. PostgreSQL can enforce that relationship:

```sql
CREATE TABLE users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(100) NOT NULL
);

CREATE TABLE orders (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    amount NUMERIC(10,2) NOT NULL,

    FOREIGN KEY (user_id) REFERENCES users(id)
);
```

```text
orders.user_id
       │
       ▼
users.id
```

The database guarantees an order can't reference a nonexistent user.

### 7. JOIN = `$lookup`

MongoDB:

```javascript
db.orders.aggregate([
    {
        $lookup: {
            from: "users",
            localField: "userId",
            foreignField: "_id",
            as: "user"
        }
    }
])
```

PostgreSQL:

```sql
SELECT
    orders.id,
    orders.amount,
    users.name,
    users.email
FROM orders
JOIN users ON orders.user_id = users.id;
```

### 8. Filtering

MongoDB:

```javascript
db.users.find({ age: { $gt: 25 } });
db.users.find({ age: { $gte: 25, $lte: 35 } });
```

PostgreSQL:

```sql
SELECT * FROM users WHERE age > 25;

SELECT * FROM users WHERE age >= 25 AND age <= 35;
```

### 9. Sorting

MongoDB: `db.users.find().sort({ age: -1 });`

PostgreSQL: `SELECT * FROM users ORDER BY age DESC;` (or `ASC`)

### 10. Pagination

MongoDB:

```javascript
db.users.find().skip(20).limit(10);
```

PostgreSQL:

```sql
SELECT * FROM users LIMIT 10 OFFSET 20;
```

**First Tech Lead interview trap**: with 100M rows, `LIMIT 20 OFFSET 50000000` is expensive — PostgreSQL still has to scan and discard 50 million rows. Prefer **cursor/keyset pagination**:

```sql
SELECT * FROM users
WHERE id > 50000000
ORDER BY id
LIMIT 20;
```

(Keyset pagination is covered in depth in [Chapter 12 §4–6](12-advanced-query-optimization.md).)

### 11. Aggregation

MongoDB:

```javascript
db.orders.aggregate([
    { $group: { _id: "$userId", total: { $sum: "$amount" } } }
])
```

PostgreSQL:

```sql
SELECT user_id, SUM(amount) AS total
FROM orders
GROUP BY user_id;
```

### 12. The relational mindset shift

MongoDB mindset: "How should I structure my document so I can retrieve it efficiently?"

PostgreSQL mindset: "What are my entities, relationships, constraints, and access patterns?"

```text
User
 │
 ├── Profile
 │
 ├── Orders
 │     ├── OrderItems
 │     └── Payment
 │
 └── Addresses
```

→ `users`, `profiles`, `orders`, `order_items`, `payments`, `addresses` tables with relationships between them.

### 13. Example: e-commerce schema

```text
users
  | 1:N
  ↓
orders
  | 1:N
  ↓
order_items
  | N:1
  ↓
products
```

```sql
users
-----
id
name
email

orders
------
id
user_id
status
total_amount
created_at

order_items
-----------
id
order_id
product_id
quantity
price

products
--------
id
name
price
```

### 14. Why not put everything in one table?

A single flat `orders` table repeating `user_name`/`user_email` on every row duplicates that data across every order the user places, creating consistency problems when the user updates their info. This is the motivation for **normalization** (covered fully in Part 2):

> Normalization reduces unnecessary duplication and maintains data consistency.

MongoDB often intentionally denormalizes for read performance. PostgreSQL commonly starts with normalized relational models and selectively denormalizes when justified by workload.

### 15. PostgreSQL data types to know

```text
INTEGER, BIGINT, NUMERIC, BOOLEAN
VARCHAR, TEXT
DATE, TIMESTAMP, TIMESTAMPTZ
UUID
JSON, JSONB
ARRAY
```

**`TIMESTAMPTZ`** — for backend systems:

```sql
created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
```

Unlike MongoDB's single BSON Date type, PostgreSQL gives several temporal types, so choosing the right one matters.

**`JSONB`** — PostgreSQL isn't purely "rigid." It can still hold flexible data:

```sql
CREATE TABLE users (
    id UUID PRIMARY KEY,
    name TEXT,
    metadata JSONB
);

INSERT INTO users (id, name, metadata)
VALUES (
    gen_random_uuid(),
    'Pulkit',
    '{"theme":"dark","language":"en"}'
);

SELECT * FROM users WHERE metadata->>'theme' = 'dark';
```

So PostgreSQL can combine: relational data + JSONB + arrays + strong constraints + transactions + powerful querying — extremely useful for modern backend systems.

### 16. First interview question

Given `users` and `orders` where a user can have many orders — embed orders inside the user document (MongoDB-style), or use two tables joined by `orders.user_id → users.id`?

For a relational design, the two-table approach is the normal starting point since orders are an independent entity in a one-to-many relationship. But don't memorize "always normalize" — the Tech Lead-level answer weighs data ownership, cardinality, update patterns, query patterns, transaction boundaries, data growth, consistency requirements, and performance.

---

## Chapter 1 checkpoint

Be comfortable translating:

```text
MongoDB                         PostgreSQL

collection                 →   table
document                   →   row
field                      →   column
ObjectId                   →   UUID / BIGINT
$match                     →   WHERE
$lookup                    →   JOIN
$group                     →   GROUP BY
$sort                      →   ORDER BY
$limit                     →   LIMIT
$skip                      →   OFFSET
unique index                →   UNIQUE
reference                   →   FOREIGN KEY
embedded document           →   JSONB / separate table
aggregation pipeline        →   SQL
```

### Exercise

Given these MongoDB collections:

```javascript
users
{
    _id,
    name,
    email
}

orders
{
    _id,
    userId,
    amount,
    status,
    createdAt
}
```

Design the PostgreSQL equivalent:

1. `users` table
2. `orders` table
3. Primary keys
4. Foreign key
5. `amount` data type
6. `createdAt` data type
7. Query to get all orders of a particular user
8. Query to get each user's total order amount


<details>
<summary>Answers</summary>

```sql
CREATE TABLE users (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,   -- 3. primary key
    name        VARCHAR(100) NOT NULL,
    email       VARCHAR(255) NOT NULL UNIQUE,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE orders (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES users(id),               -- 4. foreign key
    amount      NUMERIC(12,2) NOT NULL CHECK (amount >= 0),         -- 5. NUMERIC, never FLOAT, for money
    status      VARCHAR(20) NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()                  -- 6. TIMESTAMPTZ (time zone aware)
);

-- 7. All orders of a particular user
SELECT * FROM orders WHERE user_id = 42 ORDER BY created_at DESC;

-- 8. Each user's total order amount (users with no orders show 0)
SELECT u.id, u.name, COALESCE(SUM(o.amount), 0) AS total_amount
FROM users u
LEFT JOIN orders o ON o.user_id = u.id
GROUP BY u.id, u.name;
```

`UUID` is an equally valid choice for the primary keys ([Chapter 7 §4–6](07-production-schema-design.md)). Also add `CREATE INDEX ON orders(user_id);`, because PostgreSQL doesn't index foreign keys automatically.

</details>

---

<!-- nav -->
[Index](index.md) · [02 Tables, Data Types & CRUD →](02-tables-datatypes-crud.md)
