-- Practice schema shared by every chapter.
-- Runs automatically on the first `docker compose up` (empty volume).

CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pgcrypto; -- gen_random_uuid() for older versions, digest(), etc.

-- ---------------------------------------------------------------------------
-- Core e-commerce tables (Chapters 2–13, 18–27)
-- ---------------------------------------------------------------------------

CREATE TABLE users (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    email       VARCHAR(255) NOT NULL UNIQUE,
    age         INTEGER CHECK (age BETWEEN 13 AND 120),
    country     VARCHAR(2),
    is_active   BOOLEAN NOT NULL DEFAULT true,
    manager_id  BIGINT REFERENCES users(id),          -- for self-join examples (Chapter 3)
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    deleted_at  TIMESTAMPTZ                           -- soft delete (Chapter 7)
);

CREATE TABLE products (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(200) NOT NULL,
    category    VARCHAR(50)  NOT NULL,
    price       NUMERIC(12,2) NOT NULL CHECK (price >= 0),
    stock       INTEGER NOT NULL DEFAULT 0 CHECK (stock >= 0),
    attributes  JSONB NOT NULL DEFAULT '{}',          -- Chapter 14
    tags        TEXT[] NOT NULL DEFAULT '{}',         -- Chapter 14
    version     INTEGER NOT NULL DEFAULT 1,           -- optimistic locking (Chapter 9)
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE orders (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL REFERENCES users(id),
    amount      NUMERIC(12,2) NOT NULL CHECK (amount >= 0),
    status      VARCHAR(20) NOT NULL DEFAULT 'PENDING'
                CHECK (status IN ('PENDING', 'PAID', 'CANCELLED', 'REFUNDED')),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- Deliberately NO index on orders(user_id): Chapters 10–12 ask you to add it and compare plans.

CREATE TABLE order_items (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id    BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    product_id  BIGINT NOT NULL REFERENCES products(id),
    quantity    INTEGER NOT NULL CHECK (quantity > 0),
    unit_price  NUMERIC(12,2) NOT NULL CHECK (unit_price >= 0)
);

CREATE TABLE payments (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id        BIGINT NOT NULL REFERENCES orders(id),
    amount          NUMERIC(12,2) NOT NULL,
    status          VARCHAR(20) NOT NULL CHECK (status IN ('SUCCESS', 'FAILED', 'PENDING')),
    idempotency_key VARCHAR(100) UNIQUE,              -- Chapters 7, 13, 26
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- Transactions & locking (Chapters 8, 9, 19)
-- ---------------------------------------------------------------------------

CREATE TABLE accounts (
    id       VARCHAR(20) PRIMARY KEY,
    owner    VARCHAR(100) NOT NULL,
    balance  NUMERIC(12,2) NOT NULL CHECK (balance >= 0),
    version  INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE seats (
    id        VARCHAR(5) PRIMARY KEY,
    status    VARCHAR(20) NOT NULL DEFAULT 'AVAILABLE' CHECK (status IN ('AVAILABLE', 'BOOKED')),
    booked_by BIGINT REFERENCES users(id)
);

CREATE TABLE jobs (                                    -- SKIP LOCKED job queue (Chapter 9)
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    type        VARCHAR(50) NOT NULL,
    payload     JSONB NOT NULL DEFAULT '{}',
    status      VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- Window-function interview tables (Chapter 13)
-- ---------------------------------------------------------------------------

CREATE TABLE employees (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name        VARCHAR(100) NOT NULL,
    department  VARCHAR(50) NOT NULL,
    salary      NUMERIC(12,2) NOT NULL
);

-- ---------------------------------------------------------------------------
-- Large append-only table (Chapters 12, 14, 23)
-- ---------------------------------------------------------------------------

CREATE TABLE events (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id     BIGINT NOT NULL,
    event_type  VARCHAR(50) NOT NULL,
    payload     JSONB NOT NULL DEFAULT '{}',
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
