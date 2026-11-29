# PostgreSQL Docker Setup & Connecting

One shared practice database is used by every chapter. It runs in Docker, is pinned to PostgreSQL 17, keeps its data in a named volume, and loads a sample e-commerce dataset on first start.

Files: [setup/docker-compose.yml](setup/docker-compose.yml), [setup/init/01-schema.sql](setup/init/01-schema.sql), [setup/init/02-seed.sql](setup/init/02-seed.sql)

---

## Connection details

| Setting | Value |
|---|---|
| Host | `localhost` |
| Port | `5433` (from your machine) · `5432` (inside the container / Docker network) |
| Database | `mydb` |
| User | `postgres` |
| Password | `password` |
| Container name | `docker-postgres` |
| Connection URL | `postgresql://postgres:password@localhost:5433/mydb` |

Port `5433` is used on the host so it doesn't clash with a PostgreSQL installed directly on your machine (which uses `5432`).

> These are local practice credentials only. Never use `postgres`/`password` or the `postgres` superuser for a real application (see [Chapter 22](22-roles-permissions-tooling.md)).

---

## 1. Start the database

```bash
cd databases/postgressql/setup
docker compose up -d
docker compose ps            # wait for STATUS = healthy
docker compose logs -f       # optional: watch the init scripts run (~10–20s the first time)
```

On first start (empty volume), Docker runs every file in `setup/init/` in order:

1. `01-schema.sql` creates the tables and the `pg_stat_statements` and `pg_trgm` extensions
2. `02-seed.sql` loads deterministic sample data and runs `ANALYZE`

### If you already have the old `docker-postgres` container

The old one-line `docker run` setup used the same container name and port, so the two can't run together. That container has **no volume**, so removing it deletes its data. If you need anything from it, dump it first:

```bash
docker exec docker-postgres pg_dump -U postgres -d mydb > old-mydb-backup.sql   # optional backup
docker stop docker-postgres
docker rm docker-postgres
cd databases/postgressql/setup && docker compose up -d
```

---

## 2. Connect

### Option A — `psql` inside the container (nothing to install)

```bash
docker exec -it docker-postgres psql -U postgres -d mydb
```

Run a single query without opening a shell:

```bash
docker exec docker-postgres psql -U postgres -d mydb -c "SELECT count(*) FROM orders;"
```

Run a `.sql` file from your machine:

```bash
docker exec -i docker-postgres psql -U postgres -d mydb < my-queries.sql
```

### Option B — `psql` on your Mac

```bash
brew install libpq
brew link --force libpq        # puts psql, pg_dump, pg_restore on your PATH

psql "postgresql://postgres:password@localhost:5433/mydb"
# or
psql -h localhost -p 5433 -U postgres -d mydb   # prompts for the password
```

To skip the password prompt, either `export PGPASSWORD=password` in the current shell, or add this line to `~/.pgpass` and run `chmod 600 ~/.pgpass`:

```text
localhost:5433:mydb:postgres:password
```

### Option C — GUI client (DBeaver, TablePlus, pgAdmin, DataGrip, VS Code)

Create a new **PostgreSQL** connection with:

```text
Host:     localhost
Port:     5433
Database: mydb
User:     postgres
Password: password
SSL:      disable / prefer
```

Most clients also accept the URL directly: `postgresql://postgres:password@localhost:5433/mydb`.

### Option D — From Node.js

`.env`:

```bash
DATABASE_URL=postgresql://postgres:password@localhost:5433/mydb
```

**node-postgres (`pg`)**

```ts
import { Pool } from 'pg';

const pool = new Pool({ connectionString: process.env.DATABASE_URL });

const { rows } = await pool.query(
  'SELECT id, name FROM users WHERE id = $1',
  [1],
);
console.log(rows);
```

**TypeORM** (Chapters 16–21)

```ts
import { DataSource } from 'typeorm';

export const AppDataSource = new DataSource({
  type: 'postgres',
  host: 'localhost',
  port: 5433,
  username: 'postgres',
  password: 'password',
  database: 'mydb',
  entities: [__dirname + '/**/*.entity{.ts,.js}'],
  migrations: [__dirname + '/migrations/*{.ts,.js}'],
  synchronize: false, // tables already exist; never true in production (Chapter 20)
  logging: ['query', 'error'],
});
```

**NestJS** (`TypeOrmModule.forRoot`)

```ts
TypeOrmModule.forRoot({
  type: 'postgres',
  url: process.env.DATABASE_URL,
  autoLoadEntities: true,
  synchronize: false,
});
```

### Option E — From another container in Docker Compose

Services on the same Compose network use the **service name** and the **container port**:

```text
postgresql://postgres:password@postgres:5432/mydb
```

---

## 3. Check it works

Inside `psql`:

```sql
\dt                              -- list tables
SELECT count(*) FROM users;      -- 10000
SELECT count(*) FROM orders;     -- 100000
SELECT status, count(*) FROM orders GROUP BY status;
```

Useful `psql` commands (more in [Chapter 22](22-roles-permissions-tooling.md)):

| Command | Does |
|---|---|
| `\dt` | List tables |
| `\d orders` | Describe a table: columns, indexes, constraints |
| `\di` | List indexes |
| `\x` | Toggle expanded output (one column per line) |
| `\timing` | Show how long each query takes |
| `\e` | Edit the current query in your `$EDITOR` |
| `\q` | Quit |

---

## 4. What's in the sample database

| Table | Rows | Used in |
|---|---|---|
| `users` | 10,000 (~10% inactive, some `NULL` ages/countries, some soft-deleted, `manager_id` for self-joins) | Most chapters |
| `products` | 500 (with `attributes JSONB`, `tags TEXT[]`, `version`) | 2, 9, 14 |
| `orders` | 100,000 (skewed: 2,000 users have **no** orders) | 3, 4, 10–13 |
| `order_items` | ~250,000 | 3, 4, 25 |
| `payments` | ~70,000 | 3, 8, 26 |
| `accounts` | 3 (`A`, `B`, `C`) | 8, 9, 19 |
| `seats` | 24 | 9 |
| `jobs` | 50 | 9 (`SKIP LOCKED` queue) |
| `employees` | 9 | 13 (second-highest salary, top per department) |
| `events` | 200,000 (`payload JSONB`) | 12, 14, 23 |

`orders(user_id)` is **deliberately not indexed**, so you can run `EXPLAIN ANALYZE`, add the index, and compare the plans (Chapters 10–12).

---

## 5. Everyday commands

```bash
docker compose stop                  # stop, keep data
docker compose start                 # start again
docker compose down                  # remove container, keep the volume (data)
docker compose down -v               # remove container AND data
docker compose down -v && docker compose up -d   # full reset: re-run schema + seed
```

Back up and restore (Chapter 22):

```bash
docker exec docker-postgres pg_dump -U postgres -d mydb -Fc > mydb.dump
docker exec -i docker-postgres pg_restore -U postgres -d mydb --clean < mydb.dump
```

---

## Troubleshooting

| Problem | Fix |
|---|---|
| `port is already allocated` | Something else is on 5433, e.g. the old `docker-postgres` container. See "If you already have the old container" above, or change the host port in `docker-compose.yml` to `"5434:5432"` and use `5434` everywhere |
| `container name "/docker-postgres" is already in use` | Same as above: stop and remove the old container |
| Tables missing | Init scripts only run when the volume is **empty**. Reset with `docker compose down -v && docker compose up -d` |
| `password authentication failed` | The volume was created earlier with a different password. Reset the volume, or connect with the old password |
| `connection refused` | Container isn't healthy yet. Check `docker compose ps` and `docker compose logs` |
