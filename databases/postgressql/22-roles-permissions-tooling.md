# Chapter 22 — Roles, Permissions, psql & Database Tooling

The operational basics every backend lead is expected to know: who can do what in the database, how to work efficiently in `psql`, and how to back up, restore and inspect a running PostgreSQL.

---

## Part A — Roles and permissions

### 1. Roles, users and groups

In PostgreSQL everything is a **role**. A "user" is just a role with `LOGIN`. A "group" is a role that other roles are members of.

```sql
CREATE ROLE app_user LOGIN PASSWORD 'change-me';   -- a user (the running API)
CREATE ROLE migrator LOGIN PASSWORD 'change-me';   -- a user (CI/CD running migrations)
CREATE ROLE readonly NOLOGIN;                      -- a group
GRANT readonly TO app_user;                        -- membership
```

Useful attributes: `LOGIN`, `SUPERUSER`, `CREATEDB`, `CREATEROLE`, `CONNECTION LIMIT n`, `VALID UNTIL '2027-01-01'`.

---

### 2. The principle of least privilege

The practice setup connects as `postgres`, a **superuser** that can read every table, drop the database and bypass every permission check. A production application should never do that.

| Role | Used by | Can |
|---|---|---|
| `postgres` (superuser) | DBAs, emergencies only | Everything |
| `migrator` | CI/CD running migrations | Own the schema: `CREATE`, `ALTER`, `DROP` tables |
| `app_user` | The running API | `SELECT/INSERT/UPDATE/DELETE` on app tables, no DDL |
| `readonly` | Analysts, BI tools, support | `SELECT` only, ideally on a read replica |

If the API is compromised through SQL injection, an `app_user` can't `DROP TABLE` or read `pg_shadow`.

---

### 3. GRANT and REVOKE

Permissions exist at several levels: database → schema → table/sequence/function → column.

```sql
-- Database: who may connect
REVOKE CONNECT ON DATABASE mydb FROM PUBLIC;
GRANT  CONNECT ON DATABASE mydb TO app_user, readonly;

-- Schema: who may see objects in it (and create new ones)
REVOKE CREATE ON SCHEMA public FROM PUBLIC;   -- default since PostgreSQL 15
GRANT  USAGE  ON SCHEMA public TO app_user, readonly;

-- Tables
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO app_user;
GRANT SELECT                         ON ALL TABLES IN SCHEMA public TO readonly;

-- Sequences / identity columns (needed for INSERT)
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO app_user;

-- Column-level: hide sensitive columns
REVOKE SELECT ON users FROM readonly;
GRANT  SELECT (id, name, country, created_at) ON users TO readonly;
```

`ON ALL TABLES` only covers tables that **exist now**. Tables created by future migrations need default privileges:

```sql
ALTER DEFAULT PRIVILEGES FOR ROLE migrator IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_user;
ALTER DEFAULT PRIVILEGES FOR ROLE migrator IN SCHEMA public
    GRANT SELECT ON TABLES TO readonly;
```

Forgetting this is a classic "the deploy worked but the API gets `permission denied for table`" incident.

---

### 4. Ownership

The role that creates a table **owns** it. The owner can always `ALTER`/`DROP` it and grant on it. Have migrations run as `migrator` so that role owns everything, and keep `app_user` as a non-owner.

```sql
ALTER TABLE orders OWNER TO migrator;
```

---

### 5. Views for controlled access

Grant access to a view instead of the base table ([Chapter 15 §2](15-views-functions-triggers.md)):

```sql
CREATE VIEW support_user_lookup AS
SELECT id, name, email, created_at FROM users WHERE deleted_at IS NULL;

GRANT SELECT ON support_user_lookup TO readonly;
```

---

### 6. Row-Level Security (RLS)

Permissions control **which tables** a role can touch. RLS controls **which rows**. This is the database-enforced version of multi-tenancy ([Chapter 7 §21–23](07-production-schema-design.md), [Chapter 23 §38](23-scaling-database-architecture.md)).

```sql
ALTER TABLE orders ENABLE ROW LEVEL SECURITY;

CREATE POLICY orders_tenant_isolation ON orders
    USING (user_id = current_setting('app.current_user_id')::bigint);
```

The application sets the value per request, inside the transaction:

```sql
BEGIN;
SET LOCAL app.current_user_id = '42';
SELECT * FROM orders;        -- only user 42's orders, even with no WHERE clause
COMMIT;
```

Caveats: table owners and superusers bypass RLS unless you use `FORCE ROW LEVEL SECURITY`. Policies add a condition to every query, so index the policy column. With connection pooling, always use `SET LOCAL` (transaction-scoped), never plain `SET`.

---

### 7. Inspecting permissions

```sql
-- psql meta-commands: roles and attributes, then table privileges
\du
\dp orders
SELECT grantee, privilege_type FROM information_schema.role_table_grants WHERE table_name = 'orders';
SELECT has_table_privilege('app_user', 'orders', 'DELETE');
```

---

## Part B — Working in psql

### 8. Connecting

```bash
docker exec -it docker-postgres psql -U postgres -d mydb
psql "postgresql://postgres:password@localhost:5433/mydb"
```

Full connection options: [docker-setup.md](docker-setup.md).

### 9. Meta-commands worth memorising

| Command | Does |
|---|---|
| `\l` | List databases |
| `\c dbname` | Connect to another database |
| `\dn` | List schemas |
| `\dt` / `\dt+` | List tables (`+` adds sizes) |
| `\d orders` | Columns, indexes, constraints, FKs and triggers of a table |
| `\di` / `\dv` / `\df` | Indexes / views / functions |
| `\du` | Roles |
| `\x` (or `\x auto`) | Expanded display, one column per line, for wide rows |
| `\timing` | Print execution time of every query |
| `\e` | Open the last query in `$EDITOR` |
| `\i file.sql` | Run a SQL file |
| `\copy ... to 'file.csv' csv header` | Export to a file **on your machine** |
| `\watch 2` | Re-run the last query every 2 seconds (great for watching locks) |
| `\set ON_ERROR_ROLLBACK interactive` | Mistakes inside `BEGIN` don't abort the whole transaction |
| `\?` / `\h CREATE INDEX` | Help for meta-commands / SQL syntax |
| `\q` | Quit |

Put favourites in `~/.psqlrc`:

```text
\set ON_ERROR_ROLLBACK interactive
\x auto
\timing on
\pset null '∅'
```

`\pset null '∅'` makes NULLs visible instead of blank, which is very handy for [Chapter 5](05-nulls-views-constraints.md).

---

### 10. Importing and exporting data

```sql
-- Server-side (file path is inside the container; needs superuser or pg_write_server_files)
COPY orders TO '/tmp/orders.csv' WITH (FORMAT csv, HEADER);

-- Client-side from psql (file is on your machine; no special privileges)
\copy (SELECT * FROM orders WHERE status = 'PAID') TO 'paid_orders.csv' WITH (FORMAT csv, HEADER)
\copy products (name, category, price) FROM 'products.csv' WITH (FORMAT csv, HEADER)
```

`COPY` is far faster than row-by-row `INSERT` for bulk loads.

---

## Part C — Backup and restore tools

### 11. Logical backups: `pg_dump` / `pg_restore`

A **logical** backup is SQL or an archive describing schema and data. It's portable across versions and machines.

```bash
# Custom format (compressed, supports selective and parallel restore). Use this by default.
pg_dump -h localhost -p 5433 -U postgres -d mydb -Fc -f mydb.dump

# Plain SQL (human-readable)
pg_dump -h localhost -p 5433 -U postgres -d mydb > mydb.sql

# Only the schema, or only some tables
pg_dump -d mydb --schema-only > schema.sql
pg_dump -d mydb -t orders -t order_items -Fc -f orders.dump

# All databases plus roles (pg_dump does NOT include roles)
pg_dumpall -h localhost -p 5433 -U postgres > cluster.sql
```

Restore:

```bash
createdb -h localhost -p 5433 -U postgres mydb_restored
pg_restore -h localhost -p 5433 -U postgres -d mydb_restored -j 4 mydb.dump   # -j = parallel jobs
psql -h localhost -p 5433 -U postgres -d mydb_restored -f mydb.sql            # plain-format dumps
```

Running these through Docker without installing the tools locally:

```bash
docker exec docker-postgres pg_dump -U postgres -d mydb -Fc > mydb.dump
docker exec -i docker-postgres pg_restore -U postgres -d mydb --clean < mydb.dump
```

`pg_dump` takes a consistent snapshot (MVCC again) without blocking normal reads and writes. On very large databases it's slow to restore, though, so it can't be your only backup.

---

### 12. Physical backups and point-in-time recovery

| | Logical (`pg_dump`) | Physical (`pg_basebackup` + WAL archive) |
|---|---|---|
| What | Schema + data as SQL/archive | Copy of the data files + the write-ahead log |
| Granularity | Per database / table | Whole cluster |
| Restore speed on 1 TB | Hours (rebuilds indexes) | Much faster |
| Point-in-time recovery | No, only the moment of the dump | **Yes**, replay WAL to any second |
| Cross-version | Yes | Same major version only |

Production setups use physical backups with continuous WAL archiving (tools such as **pgBackRest**, **Barman** or **WAL-G**, or a managed service like RDS) **plus** occasional logical dumps. Concepts such as RPO, RTO and "backup ≠ recovery" are in [Chapter 24 §19–23](24-production-postgresql-typeorm.md).

**A backup you haven't restored is not a backup.** Schedule restore tests.

---

## Part D — Inspecting a running database

### 13. The system views you'll actually use

```sql
-- What is running right now?
SELECT pid, usename, state, wait_event_type, now() - query_start AS running_for, left(query, 80)
FROM pg_stat_activity
WHERE state <> 'idle'
ORDER BY running_for DESC;

-- Cancel a query (polite) or kill its connection (forceful)
SELECT pg_cancel_backend(12345);
SELECT pg_terminate_backend(12345);

-- Which queries cost the most in total? (needs pg_stat_statements, enabled in the practice setup)
SELECT calls, round(total_exec_time) AS total_ms, round(mean_exec_time::numeric, 2) AS mean_ms, left(query, 80)
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 10;

-- Who is blocking whom?
SELECT pid, pg_blocking_pids(pid) AS blocked_by, left(query, 60)
FROM pg_stat_activity
WHERE cardinality(pg_blocking_pids(pid)) > 0;

-- Table and index sizes
SELECT relname,
       pg_size_pretty(pg_total_relation_size(relid)) AS total,
       pg_size_pretty(pg_indexes_size(relid))        AS indexes
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size(relid) DESC;
```

| View | Answers |
|---|---|
| `pg_stat_activity` | Connections, running queries, waits, idle-in-transaction sessions |
| `pg_stat_statements` | Aggregated query statistics: the slowest and most frequent queries |
| `pg_locks` | Locks held and waited on ([Chapter 9](09-advanced-concurrency-locking.md)) |
| `pg_stat_user_tables` | Seq vs index scans, live and dead tuples, last (auto)vacuum and analyze |
| `pg_stat_user_indexes` | How often each index is used, to find unused ones |

---

## Chapter 22 challenge

### Q1
Create a role `api` for an application that can read and write all current **and future** tables in `public`, but can't create, alter or drop tables.

### Q2
Your support team needs to look up users by email, but must never see `password_hash`. Give two ways to do this.

### Q3
What's the difference between `COPY` and `\copy`?

### Q4
`pg_dump` vs `pg_basebackup` + WAL archiving: which one gives point-in-time recovery, and why?

### Q5 — Tech Lead
The API suddenly returns timeouts. Using only SQL, what would you check first, in what order?

<details>
<summary>Answers</summary>

**Q1**

```sql
CREATE ROLE api LOGIN PASSWORD 'change-me';
GRANT CONNECT ON DATABASE mydb TO api;
GRANT USAGE ON SCHEMA public TO api;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO api;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO api;
ALTER DEFAULT PRIVILEGES FOR ROLE migrator IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO api;
ALTER DEFAULT PRIVILEGES FOR ROLE migrator IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO api;
```

It can't create tables because it has no `CREATE` on the schema, and it can't alter or drop them because it doesn't own them.

**Q2** — (a) Column-level grant: `GRANT SELECT (id, name, email, created_at) ON users TO support;`. (b) A view without the column, with `SELECT` granted on the view only.

**Q3** — `COPY` runs **on the server**: file paths are on the database host (inside the container) and it needs elevated privileges. `\copy` is a psql command that streams the data to or from a file **on the client machine** with normal privileges.

**Q4** — Physical backup + WAL archiving. The WAL is a continuous log of every change, so you can restore the base backup and replay WAL up to any moment, e.g. one second before an accidental `DELETE`. A `pg_dump` is a single snapshot in time.

**Q5**

1. `pg_stat_activity`: how many connections, how many `active`, any `idle in transaction`, and what are they waiting on (`wait_event_type = 'Lock'`)?
2. `pg_blocking_pids()` / `pg_locks`: is one long transaction or migration blocking everyone?
3. `pg_stat_statements`: did a query's `mean_exec_time` jump (new deploy, missing index, bad plan)?
4. `pg_stat_user_tables`: sudden seq scans, or dead-tuple bloat on a hot table?
5. Then `EXPLAIN (ANALYZE, BUFFERS)` the worst query ([Chapter 12](12-advanced-query-optimization.md)).

</details>

---

<!-- nav -->
[← 21 TypeORM Performance](../../orms/typeorm/21-typeorm-performance-architecture.md) · [Index](index.md) · [23 Scaling & Architecture →](23-scaling-database-architecture.md)
