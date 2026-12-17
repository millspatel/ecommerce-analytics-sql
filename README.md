# E-commerce Analytics Database (MySQL)

A normalized MySQL database for an online store, loaded with about 28,000 realistic rows (Jan 2024 – Dec 2025), plus 20 business queries, triggers, stored procedures and an indexing study with `EXPLAIN` before and after.

## Schema

```
customers ──< orders ──< order_items >── products >── categories
    │            │
    │            └──< payments
    └──< reviews >── products
```

| Table | Rows | Notes |
|---|---|---|
| `customers` | 1,500 | unique email, phone checked with a regex `CHECK` |
| `categories` | 8 | separate table (3NF) |
| `products` | 120 | `CHECK (price > 0)`, `CHECK (stock >= 0)`, `is_active` flag |
| `orders` | 6,000 | status `ENUM('PLACED','SHIPPED','DELIVERED','CANCELLED')` |
| `order_items` | ~11,500 | composite primary key `(order_id, product_id)`; price copied at purchase time |
| `payments` | ~6,300 | UPI / card / net banking / wallet / COD; failed attempts and refunds |
| `reviews` | ~3,100 | `UNIQUE (customer_id, product_id)`, rating `CHECK 1–5` |

A view, `v_order_totals`, computes each order's value once so every report counts revenue the same way.

The sample data is generated inside MySQL with a recursive CTE and `CRC32()`, so it is the same on every run. It has the patterns real stores have: the business grows month by month, a few customers order often while many order once, bigger cities have more customers, some products are rated poorly, and accessories are bought with their main product (phone + case).

## What it shows

| Topic | Where |
|---|---|
| Normalization, keys, constraints | `01_schema.sql`: PK, FK, composite PK, `UNIQUE`, `CHECK`, `ENUM`, `ON DELETE CASCADE` |
| JOINs, GROUP BY, HAVING | most queries, e.g. Q6, Q9, Q16 |
| Subqueries | Q11 (above-average spenders), Q19 |
| Window functions | `RANK`, `DENSE_RANK`, `ROW_NUMBER`, `NTILE`, `LAG`, running `SUM() OVER`, moving average |
| CTEs | Q2–Q5, Q8, Q10, Q13, Q14, Q17; recursive CTE in the data generator |
| Stored procedures | place an order (transaction + `JSON_TABLE`), cancel an order, customer summary, monthly report |
| Triggers | stock check and stock update, restore stock on cancel, block invalid status changes, verified-buyer reviews |
| Indexing | `05_indexing.sql`: 4 indexes with `EXPLAIN` / `EXPLAIN ANALYZE` before and after |

## The 20 business queries (`04_business_queries.sql`)

1. Headline revenue, orders, customers and average order value
2. Month-over-month revenue growth (`LAG`)
3. Running total and 3-month moving average
4. Top 3 customers each month (`RANK() OVER (PARTITION BY month)`)
5. How many customers come back after their first order, and how fast
6. Products that are often bought together (self-join)
7. Top 10 products and their share of revenue
8. Best seller in every category (`DENSE_RANK`)
9. Revenue and cancellation rate by category
10. Monthly cohort retention
11. Customers who spent more than the average customer (subquery)
12. Customers who signed up but never ordered (`LEFT JOIN ... IS NULL`)
13. Customer segments by lifetime value (`NTILE(4)`)
14. Average gap between a customer's orders
15. Payment methods: share and failure rate
16. Poorly rated products with enough reviews (`HAVING`)
17. Units sold by rating band
18. Revenue by city, ranked within each state
19. Restock alert: low stock and selling fast
20. Orders by day of week and time of day

### Sample results

Products often bought together (Q6):

```
| product_a                     | product_b                | orders_together |
| Pressure Cooker (Standard)    | Steel Tiffin (Standard)  |              30 |
| Smartwatch (Standard)         | Earbuds (Standard)       |              28 |
| Mixer Grinder (Standard)      | Non-stick Pan (Standard) |              28 |
| Bluetooth Speaker (Lite)      | Power Bank (Lite)        |              28 |
| Java Programming Guide (Lite) | DSA Workbook (Lite)      |              27 |
```

Customer segments (Q13): the top quarter of customers bring in 73% of revenue.

```
| segment  | customers | avg_orders | avg_lifetime_value | revenue_share_pct |
| Platinum |       352 |        6.1 |           85629.90 |              72.9 |
| Gold     |       352 |        4.5 |           21005.28 |              17.9 |
| Silver   |       352 |        3.2 |            8411.48 |               7.2 |
| Bronze   |       352 |        1.8 |            2414.21 |               2.1 |
```

## Triggers and procedures (`03_procedures_triggers.sql`)

```sql
-- Place an order in one transaction. If any line fails, nothing is saved.
CALL sp_place_order(42, '[{"product_id": 6, "qty": 1}, {"product_id": 7, "qty": 2}]', 'UPI', @order_id);

CALL sp_cancel_order(@order_id);   -- trigger puts the stock back, payment becomes REFUNDED
CALL sp_customer_summary(42);
CALL sp_monthly_report(2025);
```

What the triggers block:

```
CALL sp_place_order(42, '[{"product_id": 13, "qty": 1}]', 'UPI', @o);
ERROR 1644 (45000): Product is not available for sale

CALL sp_place_order(42, '[{"product_id": 16, "qty": 5}]', 'CARD', @o);
ERROR 1644 (45000): Not enough stock for product 16: only 0 left

UPDATE orders SET status = 'CANCELLED' WHERE order_id = 1;
ERROR 1644 (45000): A delivered order cannot be cancelled
```

## Indexing results (`05_indexing.sql`)

| Query | Before | After |
|---|---|---|
| Delivered orders in one week | `ALL`, 6,000 rows | `range` on `(status, order_date)`, 110 rows |
| New customers in one city | `ALL`, 1,500 rows | `range` on `(city, signup_date)`, 37 rows |
| Failed payments by method | `ALL`, 6,277 rows, temporary table | `ref`, 380 rows, covering index, no temporary table |
| Average rating per product | walks the FK index, then reads each row from the table | covering index `(product_id, rating)`, `Using index` |
| `YEAR(order_date) = 2024` vs a date range | 5,282 rows (function hides the column) | 949 rows (`range`) |

## Run

Needs MySQL 8.0 or newer. Run the files in order:

```bash
mysql -u root -p < sql/01_schema.sql
mysql -u root -p < sql/02_seed_data.sql
mysql -u root -p < sql/03_procedures_triggers.sql
mysql -u root -p ecommerce_analytics < sql/04_business_queries.sql
mysql -u root -p ecommerce_analytics < sql/05_indexing.sql
```

Or open each file in MySQL Workbench and run it. The whole load takes a few seconds.
