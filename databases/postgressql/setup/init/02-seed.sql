-- Deterministic sample data. setseed() makes random() repeatable, so everyone gets the same rows.
-- Sizes: 10k users, 500 products, 100k orders, ~250k order_items, ~70k payments, 200k events.
-- Takes ~10–20 seconds on first start.

SELECT setseed(0.42);

-- Users -----------------------------------------------------------------------
INSERT INTO users (name, email, age, country, is_active, created_at)
SELECT
    'User ' || g,
    'user' || g || '@example.com',
    CASE WHEN g % 17 = 0 THEN NULL ELSE 18 + (g % 50) END,           -- some NULL ages (Chapter 5)
    (ARRAY['IN','US','GB','DE','SG', NULL])[1 + (g % 6)],            -- some NULL countries
    g % 10 <> 0,                                                     -- 10% inactive
    now() - (random() * interval '730 days')
FROM generate_series(1, 10000) AS g;

-- Managers for self-join examples: users 2..200 report to user 1..10
UPDATE users SET manager_id = 1 + (id % 10) WHERE id BETWEEN 11 AND 200;

-- A few soft-deleted users
UPDATE users SET deleted_at = now() - interval '10 days' WHERE id % 250 = 0;

-- Products --------------------------------------------------------------------
INSERT INTO products (name, category, price, stock, attributes, tags)
SELECT
    'Product ' || g,
    (ARRAY['electronics','books','clothing','home','sports'])[1 + (g % 5)],
    round((50 + random() * 9950)::numeric, 2),
    (random() * 200)::int,
    jsonb_build_object(
        'brand', (ARRAY['Acme','Globex','Initech','Umbrella'])[1 + (g % 4)],
        'color', (ARRAY['red','blue','black','white'])[1 + (g % 4)],
        'warranty_months', (g % 4) * 6
    ),
    CASE WHEN g % 3 = 0 THEN ARRAY['sale'] ELSE ARRAY['new'] END
FROM generate_series(1, 500) AS g;

-- Orders: 100k, skewed so some users have many orders and ~20% have none ------
INSERT INTO orders (user_id, amount, status, created_at)
SELECT
    1 + floor(power(random(), 1.5) * 8000)::bigint,                  -- users 8001..10000 never order
    round((100 + random() * 20000)::numeric, 2),
    (ARRAY['PAID','PAID','PAID','PENDING','CANCELLED','REFUNDED'])[1 + floor(random() * 6)::int],
    now() - (random() * interval '365 days')
FROM generate_series(1, 100000);

-- Order items: 1–4 per order
INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT o.id, p.id, 1 + floor(random() * 3)::int, p.price
FROM orders o
CROSS JOIN LATERAL generate_series(1, 1 + (o.id % 4)::int) AS n
JOIN products p ON p.id = 1 + ((o.id * 7 + n * 13) % 500);

-- Payments for PAID and REFUNDED orders (+ a few failures)
INSERT INTO payments (order_id, amount, status, idempotency_key, created_at)
SELECT id, amount, 'SUCCESS', 'pay-' || id, created_at + interval '1 minute'
FROM orders WHERE status IN ('PAID', 'REFUNDED');

INSERT INTO payments (order_id, amount, status, idempotency_key, created_at)
SELECT id, amount, 'FAILED', 'pay-fail-' || id, created_at + interval '30 seconds'
FROM orders WHERE status = 'PENDING' AND id % 5 = 0;

-- Accounts, seats, jobs -------------------------------------------------------
INSERT INTO accounts (id, owner, balance) VALUES
    ('A', 'Alice', 10000), ('B', 'Bob', 5000), ('C', 'Carol', 0);

INSERT INTO seats (id)
SELECT r || n FROM unnest(ARRAY['A','B','C','D']) AS r, generate_series(1, 6) AS n;

INSERT INTO jobs (type, payload)
SELECT 'send_email', jsonb_build_object('user_id', g) FROM generate_series(1, 50) AS g;

-- Employees (Chapter 13 interview queries) ------------------------------------
INSERT INTO employees (name, department, salary) VALUES
    ('A', 'Engineering', 100000), ('B', 'Engineering', 120000), ('C', 'Engineering', 90000),
    ('F', 'Engineering', 120000), ('D', 'HR', 80000), ('E', 'HR', 70000),
    ('G', 'Sales', 65000), ('H', 'Sales', 72000), ('I', 'Sales', 72000);

-- Events: 200k rows of JSONB payloads ------------------------------------------
INSERT INTO events (user_id, event_type, payload, created_at)
SELECT
    1 + (g % 10000),
    (ARRAY['page_view','add_to_cart','checkout','search'])[1 + (g % 4)],
    jsonb_build_object('path', '/p/' || (g % 500), 'device', (ARRAY['web','ios','android'])[1 + (g % 3)]),
    now() - (random() * interval '180 days')
FROM generate_series(1, 200000) AS g;

-- Refresh planner statistics so EXPLAIN output is realistic from the start.
ANALYZE;
