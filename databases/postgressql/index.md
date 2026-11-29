# PostgreSQL for MongoDB Developers — Index

**Track:** Databases (Senior Backend / Tech Lead interview depth)
**Approach:** Every PostgreSQL concept is mapped back to MongoDB/Mongoose knowledge
**Stack used in examples:** PostgreSQL 17 + TypeORM + NestJS
**Practice database:** [docker-setup.md](docker-setup.md). One Docker Compose setup with a seeded e-commerce dataset that every chapter's exercises run against

> Chapters 16–21 cover TypeORM and live in [orms/typeorm/](../../orms/typeorm/). They're linked below in course order.
>
> Every chapter ends with a challenge and collapsible **Answers**. Try the challenge before opening them.

---

## Setup

| File | Description |
|---|---|
| [Docker setup & connecting](docker-setup.md) | Start the practice database. Connect via psql, GUI clients, Node.js `pg`, TypeORM and NestJS |
| [Roadmap (external reference)](roadmap.md) | The roadmap.sh PostgreSQL outline, mapped to the chapters below |

---

## Part 1 — SQL Fundamentals

| # | Chapter | Topics |
|---|---|---|
| 01 | [Introduction & MongoDB → PostgreSQL Mental Model](01-introduction-mongodb-mental-model.md) | Why relational, PostgreSQL vs MySQL vs MongoDB, mapping collections/documents to tables/rows |
| 02 | [Tables, Data Types & CRUD](02-tables-datatypes-crud.md) | `CREATE TABLE`, data types, `INSERT`/`SELECT`/`UPDATE`/`DELETE`, `RETURNING`, `LIMIT`/`OFFSET` |
| 03 | [JOINs](03-joins.md) | `INNER`/`LEFT`/`FULL`/self/`CROSS` joins, anti-joins, row multiplication, `UNION`, `LATERAL` |
| 04 | [Aggregations, GROUP BY, HAVING, Subqueries & CTEs](04-aggregations-groupby-having-subqueries-ctes.md) | Aggregate functions, `WHERE` vs `HAVING`, `EXISTS`, CTEs |
| 05 | [NULLs, Conditional Logic, Views & Constraints](05-nulls-views-constraints.md) | Three-valued logic, the `NOT IN` trap, `CASE`/`FILTER`, views, `CHECK`/`EXCLUDE`/generated/deferrable constraints |

## Part 2 — Database Design

| # | Chapter | Topics |
|---|---|---|
| 06 | [Relationships & Database Design](06-relationships-database-design.md) | 1:1, 1:N, N:M, junction tables, cascades, normalization and 1NF/2NF/3NF |
| 07 | [Production Schema Design](07-production-schema-design.md) | UUID vs BIGINT, soft delete, ENUM vs VARCHAR, JSONB, idempotency, multi-tenancy |

## Part 3 — Transactions & Concurrency

| # | Chapter | Topics |
|---|---|---|
| 08 | [Transactions, ACID, Concurrency & MVCC](08-transactions-acid-mvcc.md) | ACID, lost updates, `FOR UPDATE`, isolation levels, MVCC, VACUUM, long transactions |
| 09 | [Advanced Concurrency & Locking](09-advanced-concurrency-locking.md) | Row lock modes, deadlocks, `SKIP LOCKED` job queues, optimistic locking, `SERIALIZABLE` |

## Part 4 — Performance

| # | Chapter | Topics |
|---|---|---|
| 10 | [Indexes & Query Performance](10-indexes-query-performance.md) | B-tree, composite and partial indexes, GIN, selectivity, HOT updates, index bloat |
| 11 | [EXPLAIN ANALYZE & Query Optimization](11-explain-analyze-query-optimization.md) | Scan types, join algorithms, estimates vs actuals, covering indexes |
| 12 | [Advanced Query Optimization](12-advanced-query-optimization.md) | Keyset pagination, partial-index matching, extended statistics, `BUFFERS`, 100M-row tables |

## Part 5 — Advanced SQL & PostgreSQL Features

| # | Chapter | Topics |
|---|---|---|
| 13 | [Window Functions, UPSERT & Interview Queries](13-window-functions-upsert-interview-queries.md) | `CASE`, `COALESCE`, `DISTINCT ON`, `ROW_NUMBER`/`RANK`/`LAG`, `ON CONFLICT` |
| 14 | [JSONB, Arrays, Full-Text Search & Extensions](14-jsonb-arrays-search-extensions.md) | JSONB + GIN, arrays, `tsvector`, `pg_trgm`, `pgvector`, `citext` |
| 15 | [Views, Functions, Triggers & Choosing Features](15-views-functions-triggers.md) | Views vs materialized views, SQL/plpgsql functions, volatility, triggers, feature selection |

## Part 6 — TypeORM (in [orms/typeorm/](../../orms/typeorm/))

| # | Chapter | Topics |
|---|---|---|
| 16 | [TypeORM Fundamentals](../../orms/typeorm/16-typeorm-fundamentals.md) | Entities, columns, repositories, CRUD in NestJS |
| 17 | [TypeORM Relationships](../../orms/typeorm/17-typeorm-relationships.md) | `@ManyToOne`, `@OneToMany`, many-to-many, N+1 |
| 18 | [TypeORM QueryBuilder](../../orms/typeorm/18-typeorm-querybuilder.md) | Parameters, joins, aggregation, pagination, dynamic filters |
| 19 | [TypeORM Transactions & Concurrency](../../orms/typeorm/19-typeorm-transactions-concurrency.md) | Transactions, locking, QueryRunner, idempotency |
| 20 | [TypeORM Migrations & Production Changes](../../orms/typeorm/20-typeorm-migrations-production.md) | Migrations, expand → migrate → contract, safe schema changes |
| 21 | [TypeORM Performance & Architecture](../../orms/typeorm/21-typeorm-performance-architecture.md) | Pooling, hydration cost, logging, repository architecture |

Also see: [TypeORM interview Q&A](../../orms/typeorm/typeorm-interview-qa.md)

## Part 7 — Operations & Scaling

| # | Chapter | Topics |
|---|---|---|
| 22 | [Roles, Permissions, psql & Tooling](22-roles-permissions-tooling.md) | Least privilege, `GRANT`/default privileges, RLS, psql, `COPY`, `pg_dump`/`pg_restore`, `pg_stat_*` |
| 23 | [Scaling & Database Architecture](23-scaling-database-architecture.md) | PgBouncer, read replicas, replication lag, partitioning, sharding, caching |
| 24 | [Production PostgreSQL + TypeORM](24-production-postgresql-typeorm.md) | Production config, zero-downtime migrations, monitoring, backups, PITR, autovacuum |

## Part 8 — Putting It Together

| # | Chapter | Topics |
|---|---|---|
| 25 | [Production NestJS + PostgreSQL + TypeORM Project](25-production-nestjs-project.md) | E-commerce orders, inventory race conditions, outbox pattern |
| 26 | [Distributed Transactions & Saga Pattern](26-distributed-transactions-saga.md) | Sagas, compensation, outbox, idempotent consumers, DLQs |
| 27 | [Senior Backend / Tech Lead Capstone](27-senior-backend-capstone.md) | High-scale order + payment + inventory platform |
