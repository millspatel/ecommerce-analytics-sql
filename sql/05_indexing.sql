-- =====================================================================
-- E-commerce Analytics Database : indexing with EXPLAIN before / after
-- Each block runs EXPLAIN on a common query, adds an index, and runs
-- EXPLAIN again. Compare the "type", "key", "rows" and "Extra" columns.
-- To run this file again, first run the DROP INDEX lines at the bottom.
-- =====================================================================

USE ecommerce_analytics;
ANALYZE TABLE customers, orders, payments, reviews;

-- ---------------------------------------------------------------------
-- 1. Delivered orders in one week (dashboard filter)
-- ---------------------------------------------------------------------
-- BEFORE: type = ALL, full scan of every order
EXPLAIN
SELECT order_id, customer_id, order_date
FROM orders
WHERE status = 'DELIVERED'
  AND order_date >= '2025-12-01' AND order_date < '2025-12-08';

-- Equality column first, range column second
CREATE INDEX idx_orders_status_date ON orders (status, order_date);

-- AFTER: type = range on idx_orders_status_date, only the matching rows are read
EXPLAIN
SELECT order_id, customer_id, order_date
FROM orders
WHERE status = 'DELIVERED'
  AND order_date >= '2025-12-01' AND order_date < '2025-12-08';

EXPLAIN ANALYZE
SELECT order_id, customer_id, order_date
FROM orders
WHERE status = 'DELIVERED'
  AND order_date >= '2025-12-01' AND order_date < '2025-12-08';

-- ---------------------------------------------------------------------
-- 2. New customers in one city (marketing list)
-- ---------------------------------------------------------------------
-- BEFORE: type = ALL on customers
EXPLAIN
SELECT customer_id, first_name, last_name, email
FROM customers
WHERE city = 'Ahmedabad' AND signup_date >= '2025-09-01';

CREATE INDEX idx_customers_city_signup ON customers (city, signup_date);

-- AFTER: type = range on idx_customers_city_signup
EXPLAIN
SELECT customer_id, first_name, last_name, email
FROM customers
WHERE city = 'Ahmedabad' AND signup_date >= '2025-09-01';

-- ---------------------------------------------------------------------
-- 3. Failed payments by method (covering index)
-- ---------------------------------------------------------------------
-- BEFORE: type = ALL, then a temporary table for GROUP BY
EXPLAIN
SELECT method, COUNT(*) AS failures, SUM(amount) AS amount_at_risk
FROM payments
WHERE status = 'FAILED'
GROUP BY method;

-- All three columns the query needs are in the index, so the table itself is never read
CREATE INDEX idx_payments_status_method_amount ON payments (status, method, amount);

-- AFTER: type = ref, Extra = "Using index" (covering), no temporary table
EXPLAIN
SELECT method, COUNT(*) AS failures, SUM(amount) AS amount_at_risk
FROM payments
WHERE status = 'FAILED'
GROUP BY method;

-- ---------------------------------------------------------------------
-- 4. Average rating per product (covering index vs foreign-key index)
-- ---------------------------------------------------------------------
-- BEFORE: InnoDB already indexes the product_id foreign key, but every
-- row still has to be fetched from the table to read rating
EXPLAIN
SELECT product_id, COUNT(*) AS reviews, AVG(rating) AS avg_rating
FROM reviews
GROUP BY product_id;

CREATE INDEX idx_reviews_product_rating ON reviews (product_id, rating);

-- AFTER: Extra = "Using index", answered from the index alone
EXPLAIN
SELECT product_id, COUNT(*) AS reviews, AVG(rating) AS avg_rating
FROM reviews
GROUP BY product_id;

-- ---------------------------------------------------------------------
-- 5. When an index does NOT help: a function on the column
-- ---------------------------------------------------------------------
-- YEAR(order_date) hides order_date from the index: only the status part
-- is used, so all ~5,300 delivered orders are read
EXPLAIN
SELECT COUNT(*) FROM orders WHERE status = 'DELIVERED' AND YEAR(order_date) = 2024;

-- Rewritten as a range, both index columns are used: ~950 rows
EXPLAIN
SELECT COUNT(*) FROM orders
WHERE status = 'DELIVERED' AND order_date >= '2024-01-01' AND order_date < '2025-01-01';

SHOW INDEX FROM orders;

-- ---------------------------------------------------------------------
-- Cleanup (run these to repeat the before/after demo)
-- ---------------------------------------------------------------------
-- DROP INDEX idx_orders_status_date            ON orders;
-- DROP INDEX idx_customers_city_signup         ON customers;
-- DROP INDEX idx_payments_status_method_amount ON payments;
-- DROP INDEX idx_reviews_product_rating        ON reviews;
