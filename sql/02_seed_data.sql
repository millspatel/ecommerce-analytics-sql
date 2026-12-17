-- =====================================================================
-- E-commerce Analytics Database : sample data
-- Generates about 30,000 realistic rows covering Jan 2024 - Dec 2025:
--   1,500 customers, 120 products in 8 categories, ~6,000 orders,
--   ~11,000 order lines, ~6,000 payments, ~3,000 reviews.
--
-- The data is deterministic: random-looking values come from CRC32()
-- of a fixed string, so every run produces exactly the same rows.
-- Run this BEFORE 03_procedures_triggers.sql (the stock triggers would
-- otherwise fire while loading history).
-- =====================================================================

USE ecommerce_analytics;
SET SESSION cte_max_recursion_depth = 20000;

-- ---------- helper tables (dropped at the end) ----------
DROP TABLE IF EXISTS seed_numbers, seed_first_names, seed_last_names, seed_cities, seed_items, seed_variants;

CREATE TABLE seed_numbers (n INT PRIMARY KEY);
INSERT INTO seed_numbers (n)
WITH RECURSIVE seq AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM seq WHERE n < 20000)
SELECT n FROM seq;

CREATE TABLE seed_first_names (id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50));
INSERT INTO seed_first_names (name) VALUES
('Aarav'),('Vivaan'),('Aditya'),('Vihaan'),('Arjun'),('Sai'),('Reyansh'),('Krishna'),('Ishaan'),('Rohan'),
('Ravi'),('Karan'),('Rahul'),('Amit'),('Nikhil'),('Harsh'),('Yash'),('Dhruv'),('Kunal'),('Manav'),
('Aadhya'),('Ananya'),('Diya'),('Isha'),('Kavya'),('Meera'),('Neha'),('Pooja'),('Priya'),('Riya'),
('Saanvi'),('Sneha'),('Tanvi'),('Asha'),('Nisha'),('Kriti'),('Shreya'),('Jiya'),('Hetal'),('Khushi');

CREATE TABLE seed_last_names (id INT AUTO_INCREMENT PRIMARY KEY, name VARCHAR(50));
INSERT INTO seed_last_names (name) VALUES
('Patel'),('Shah'),('Mehta'),('Desai'),('Joshi'),('Sharma'),('Verma'),('Gupta'),('Singh'),('Kumar'),
('Reddy'),('Nair'),('Iyer'),('Rao'),('Pillai'),('Chauhan'),('Thakkar'),('Trivedi'),('Pandya'),('Bhatt'),
('Agarwal'),('Jain'),('Kapoor'),('Malhotra'),('Bose'),('Das'),('Mishra'),('Yadav'),('Kulkarni'),('Saxena');

CREATE TABLE seed_cities (id INT AUTO_INCREMENT PRIMARY KEY, city VARCHAR(60), state VARCHAR(60));
INSERT INTO seed_cities (city, state) VALUES
('Ahmedabad','Gujarat'),('Surat','Gujarat'),('Vadodara','Gujarat'),('Rajkot','Gujarat'),('Mehsana','Gujarat'),
('Mumbai','Maharashtra'),('Pune','Maharashtra'),('Nagpur','Maharashtra'),
('Bengaluru','Karnataka'),('Mysuru','Karnataka'),
('Delhi','Delhi'),('Jaipur','Rajasthan'),('Udaipur','Rajasthan'),
('Hyderabad','Telangana'),('Chennai','Tamil Nadu'),('Coimbatore','Tamil Nadu'),
('Kolkata','West Bengal'),('Lucknow','Uttar Pradesh'),('Indore','Madhya Pradesh'),('Kochi','Kerala');

-- 5 item types per category. Slots 1-2 and 3-4 go together (phone + case),
-- which is what the "bought together" query should discover.
CREATE TABLE seed_items (category_id INT, slot INT, item VARCHAR(80), base_price DECIMAL(10,2));
INSERT INTO categories (name) VALUES
('Electronics'),('Mobiles'),('Fashion'),('Home & Kitchen'),('Books'),('Sports'),('Beauty'),('Grocery');
INSERT INTO seed_items VALUES
(1,1,'Laptop',45000),(1,2,'Laptop Bag',1500),(1,3,'Bluetooth Speaker',2500),(1,4,'Power Bank',1200),(1,5,'Wireless Mouse',700),
(2,1,'Smartphone',15000),(2,2,'Phone Case',400),(2,3,'Smartwatch',4000),(2,4,'Earbuds',1800),(2,5,'Fast Charger',900),
(3,1,'Running Shoes',2800),(3,2,'Sports Socks',300),(3,3,'Denim Jeans',1800),(3,4,'Cotton T-Shirt',600),(3,5,'Sunglasses',1200),
(4,1,'Pressure Cooker',2200),(4,2,'Steel Tiffin',700),(4,3,'Mixer Grinder',3500),(4,4,'Non-stick Pan',1100),(4,5,'Water Bottle',450),
(5,1,'Java Programming Guide',650),(5,2,'DSA Workbook',450),(5,3,'SQL Cookbook',550),(5,4,'Interview Prep Book',400),(5,5,'Notebook Pack',250),
(6,1,'Cricket Bat',2500),(6,2,'Cricket Ball',350),(6,3,'Yoga Mat',900),(6,4,'Resistance Bands',600),(6,5,'Badminton Racket',1400),
(7,1,'Face Wash',250),(7,2,'Moisturizer',400),(7,3,'Shampoo',350),(7,4,'Conditioner',380),(7,5,'Sunscreen',450),
(8,1,'Basmati Rice 5kg',650),(8,2,'Toor Dal 1kg',180),(8,3,'Green Tea 100 bags',350),(8,4,'Honey 500g',300),(8,5,'Dry Fruits Mix',700);

CREATE TABLE seed_variants (variant INT, label VARCHAR(20), multiplier DECIMAL(4,2));
INSERT INTO seed_variants VALUES (1,'Lite',0.75),(2,'Standard',1.00),(3,'Premium',1.50);

-- ---------- products: 8 categories x 3 variants x 5 items = 120 ----------
-- product_id = (category-1)*15 + (variant-1)*5 + slot
INSERT INTO products (name, category_id, price, stock, is_active)
SELECT CONCAT(i.item, ' (', v.label, ')'),
       i.category_id,
       ROUND(i.base_price * v.multiplier, -1) - 1,           -- prices like 1499, 33749
       0, TRUE
FROM seed_items i
CROSS JOIN seed_variants v
ORDER BY i.category_id, v.variant, i.slot;

-- ---------- customers: more people sign up as the shop grows ----------
INSERT INTO customers (first_name, last_name, email, phone, city, state, signup_date)
SELECT f.name,
       l.name,
       LOWER(CONCAT(f.name, '.', l.name, s.n, '@example.com')),
       CONCAT(6 + CRC32(CONCAT('ph', s.n)) % 4, LPAD(CRC32(CONCAT('pn', s.n)) % 1000000000, 9, '0')),
       c.city,
       c.state,
       DATE_ADD('2024-01-01', INTERVAL FLOOR(670 * POW((CRC32(CONCAT('sd', s.n)) % 10000) / 10000, 0.75)) DAY)
FROM seed_numbers s
JOIN seed_first_names f ON f.id = 1 + CRC32(CONCAT('fn', s.n)) % 40
JOIN seed_last_names  l ON l.id = 1 + CRC32(CONCAT('ln', s.n)) % 30
-- bigger cities get more customers: squaring pushes picks toward the first ids
JOIN seed_cities      c ON c.id = 1 + FLOOR(20 * POW((CRC32(CONCAT('ct', s.n)) % 10000) / 10000, 1.6))
WHERE s.n <= 1500
ORDER BY s.n;

-- ---------- orders: some customers order often, many order once ----------
INSERT INTO orders (customer_id, order_date, status)
SELECT x.customer_id,
       x.order_date,
       CASE
           WHEN CRC32(CONCAT('st', x.n)) % 100 < 9            THEN 'CANCELLED'
           WHEN x.order_date >= '2025-12-27'                  THEN 'PLACED'
           WHEN x.order_date >= '2025-12-20'                  THEN 'SHIPPED'
           ELSE 'DELIVERED'
       END
FROM (
    SELECT s.n,
           c.customer_id,
           TIMESTAMPADD(SECOND,
                        CRC32(CONCAT('tm', s.n)) % 86400,
                        DATE_ADD(c.signup_date, INTERVAL FLOOR(
                            POW((CRC32(CONCAT('od', s.n)) % 10000) / 10000, 1.4)
                            * (DATEDIFF('2025-12-31', c.signup_date) + 1)) DAY)) AS order_date
    FROM seed_numbers s
    JOIN customers c
      ON c.customer_id = 1 + FLOOR(1500 * POW((CRC32(CONCAT('oc', s.n)) % 10000) / 10000, 1.7))
    WHERE s.n <= 6000
) x
ORDER BY x.order_date;

-- ---------- order_items: 1-4 lines per order; 45% of second lines are the matching accessory ----------
INSERT IGNORE INTO order_items (order_id, product_id, quantity, unit_price)
SELECT x.order_id, x.product_id, x.quantity, p.price
FROM (
    SELECT b.order_id,
           k.n AS line_no,
           CASE
               WHEN k.n = 1 THEN b.p1
               WHEN k.n = 2 AND CRC32(CONCAT('pair', b.order_id)) % 100 < 45
                   THEN b.p1 - b.slot + CASE b.slot WHEN 1 THEN 2 WHEN 2 THEN 1 WHEN 3 THEN 4 WHEN 4 THEN 3 ELSE 1 END
               ELSE 1 + CRC32(CONCAT('it', b.order_id, '-', k.n)) % 120
           END AS product_id,
           1 + (CRC32(CONCAT('qt', b.order_id, '-', k.n)) % 10 >= 7)
             + (CRC32(CONCAT('qt', b.order_id, '-', k.n)) % 10 >= 9) AS quantity
    FROM (
        SELECT order_id, p1, (p1 - 1) % 5 + 1 AS slot
        FROM (SELECT order_id, 1 + CRC32(CONCAT('it', order_id, '-1')) % 120 AS p1 FROM orders) t
    ) b
    JOIN seed_numbers k
      ON k.n <= 1 + FLOOR(4 * POW((CRC32(CONCAT('nl', b.order_id)) % 10000) / 10000, 2))
) x
JOIN products p ON p.product_id = x.product_id
ORDER BY x.order_id, x.line_no;

-- ---------- payments ----------
CREATE TABLE seed_order_payment AS
SELECT t.order_id, t.order_date, t.status, t.order_total,
       CASE
           WHEN r < 40 THEN 'UPI'
           WHEN r < 65 THEN 'CARD'
           WHEN r < 75 THEN 'NETBANKING'
           WHEN r < 85 THEN 'WALLET'
           ELSE 'COD'
       END AS method,
       CRC32(CONCAT('pf', t.order_id)) % 100 AS fail_roll
FROM (SELECT v.*, CRC32(CONCAT('pm', v.order_id)) % 100 AS r FROM v_order_totals v) t;

-- a failed attempt before some online payments
INSERT INTO payments (order_id, method, amount, status, paid_at)
SELECT order_id, method, order_total, 'FAILED', order_date
FROM seed_order_payment
WHERE method <> 'COD' AND fail_roll < 7;

-- the successful payment (COD is collected on delivery)
INSERT INTO payments (order_id, method, amount, status, paid_at)
SELECT order_id, method, order_total, 'SUCCESS',
       CASE WHEN method = 'COD' THEN DATE_ADD(order_date, INTERVAL 4 DAY)
            ELSE DATE_ADD(order_date, INTERVAL 2 MINUTE) END
FROM seed_order_payment
WHERE (method <> 'COD' AND status <> 'CANCELLED')
   OR (method = 'COD' AND status = 'DELIVERED');

-- prepaid orders that were cancelled are refunded
INSERT INTO payments (order_id, method, amount, status, paid_at)
SELECT order_id, method, order_total, 'REFUNDED', DATE_ADD(order_date, INTERVAL 1 DAY)
FROM seed_order_payment
WHERE method <> 'COD' AND status = 'CANCELLED';

-- ---------- reviews: about 30% of delivered items; some products are simply worse ----------
INSERT IGNORE INTO reviews (customer_id, product_id, rating, comment, review_date)
SELECT y.customer_id, y.product_id, y.rating,
       ELT(y.rating, 'Very poor quality, would not buy again',
                     'Not worth the price',
                     'Okay for the price',
                     'Good product, happy with it',
                     'Excellent, highly recommended'),
       LEAST(DATE('2025-12-31'), DATE_ADD(DATE(y.order_date), INTERVAL y.delay DAY))
FROM (
    SELECT o.customer_id, oi.product_id, o.order_date,
           5 + CRC32(CONCAT('rd', o.order_id, oi.product_id)) % 15 AS delay,
           LEAST(5, GREATEST(1,
               CASE WHEN CRC32(CONCAT('ql', oi.product_id)) % 100 < 12 THEN 2
                    WHEN CRC32(CONCAT('ql', oi.product_id)) % 100 < 45 THEN 3
                    ELSE 4 END
             + CASE WHEN CRC32(CONCAT('rn', o.order_id, oi.product_id)) % 100 < 20 THEN -1
                    WHEN CRC32(CONCAT('rn', o.order_id, oi.product_id)) % 100 < 60 THEN 0
                    ELSE 1 END)) AS rating
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.status = 'DELIVERED'
      AND CRC32(CONCAT('rv', o.order_id, oi.product_id)) % 100 < 30
    ORDER BY o.order_date
) y;

-- ---------- current stock levels; a few products are discontinued ----------
UPDATE products SET stock = CRC32(CONCAT('sk', product_id)) % 300;
UPDATE products SET stock = CRC32(CONCAT('sk', product_id)) % 12 WHERE CRC32(CONCAT('lo', product_id)) % 100 < 10;
UPDATE products SET is_active = FALSE WHERE product_id IN (13, 58, 104);

DROP TABLE seed_numbers, seed_first_names, seed_last_names, seed_cities, seed_items, seed_variants, seed_order_payment;

-- ---------- row counts ----------
SELECT 'customers' AS table_name, COUNT(*) AS row_count FROM customers
UNION ALL SELECT 'categories',  COUNT(*) FROM categories
UNION ALL SELECT 'products',    COUNT(*) FROM products
UNION ALL SELECT 'orders',      COUNT(*) FROM orders
UNION ALL SELECT 'order_items', COUNT(*) FROM order_items
UNION ALL SELECT 'payments',    COUNT(*) FROM payments
UNION ALL SELECT 'reviews',     COUNT(*) FROM reviews;
