-- =====================================================================
-- E-commerce Analytics Database : 20 business queries
-- Revenue always means delivered/shipped/placed orders, never cancelled ones.
-- =====================================================================

USE ecommerce_analytics;

-- ---------------------------------------------------------------------
-- Q1. Headline numbers: revenue, orders, customers, average order value
-- ---------------------------------------------------------------------
SELECT COUNT(*)                         AS orders,
       COUNT(DISTINCT customer_id)      AS buying_customers,
       SUM(order_total)                 AS revenue,
       ROUND(AVG(order_total), 2)       AS avg_order_value
FROM v_order_totals
WHERE status <> 'CANCELLED';

-- ---------------------------------------------------------------------
-- Q2. Month-over-month revenue growth (LAG window function)
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m') AS month,
           SUM(order_total)                 AS revenue
    FROM v_order_totals
    WHERE status <> 'CANCELLED'
    GROUP BY month
)
SELECT month,
       revenue,
       LAG(revenue) OVER (ORDER BY month)                                   AS prev_month,
       ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY month))
                 / LAG(revenue) OVER (ORDER BY month), 1)                   AS growth_pct
FROM monthly
ORDER BY month;

-- ---------------------------------------------------------------------
-- Q3. Running total of revenue and 3-month moving average
-- ---------------------------------------------------------------------
WITH monthly AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m') AS month,
           SUM(order_total)                 AS revenue
    FROM v_order_totals
    WHERE status <> 'CANCELLED'
    GROUP BY month
)
SELECT month,
       revenue,
       SUM(revenue) OVER (ORDER BY month ROWS UNBOUNDED PRECEDING)            AS running_total,
       ROUND(AVG(revenue) OVER (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2)
                                                                             AS moving_avg_3m
FROM monthly
ORDER BY month;

-- ---------------------------------------------------------------------
-- Q4. Top 3 customers each month (RANK partitioned by month)
-- ---------------------------------------------------------------------
WITH customer_month AS (
    SELECT DATE_FORMAT(t.order_date, '%Y-%m') AS month,
           t.customer_id,
           SUM(t.order_total)                 AS spent
    FROM v_order_totals t
    WHERE t.status <> 'CANCELLED'
    GROUP BY month, t.customer_id
),
ranked AS (
    SELECT cm.*,
           RANK() OVER (PARTITION BY month ORDER BY spent DESC) AS rnk
    FROM customer_month cm
)
SELECT r.month, r.rnk, CONCAT(c.first_name, ' ', c.last_name) AS customer, c.city, r.spent
FROM ranked r
JOIN customers c ON c.customer_id = r.customer_id
WHERE r.rnk <= 3
ORDER BY r.month, r.rnk;

-- ---------------------------------------------------------------------
-- Q5. Repeat customers: how many came back after their first order,
--     and how many came back within 90 days
-- ---------------------------------------------------------------------
WITH customer_orders AS (
    SELECT customer_id,
           order_date,
           ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY order_date) AS order_no
    FROM orders
    WHERE status <> 'CANCELLED'
),
first_second AS (
    SELECT customer_id,
           MAX(CASE WHEN order_no = 1 THEN order_date END) AS first_order,
           MAX(CASE WHEN order_no = 2 THEN order_date END) AS second_order
    FROM customer_orders
    GROUP BY customer_id
)
SELECT COUNT(*)                                                              AS customers_with_orders,
       SUM(second_order IS NOT NULL)                                         AS came_back,
       ROUND(100 * AVG(second_order IS NOT NULL), 1)                         AS repeat_rate_pct,
       SUM(DATEDIFF(second_order, first_order) <= 90)                        AS came_back_within_90_days,
       ROUND(AVG(DATEDIFF(second_order, first_order)), 1)                    AS avg_days_to_second_order
FROM first_second;

-- ---------------------------------------------------------------------
-- Q6. Products that are often bought together (self-join on order_items)
-- ---------------------------------------------------------------------
SELECT pa.name               AS product_a,
       pb.name               AS product_b,
       COUNT(*)              AS orders_together
FROM order_items a
JOIN order_items b ON b.order_id = a.order_id AND b.product_id > a.product_id
JOIN orders o      ON o.order_id = a.order_id AND o.status <> 'CANCELLED'
JOIN products pa   ON pa.product_id = a.product_id
JOIN products pb   ON pb.product_id = b.product_id
GROUP BY pa.product_id, pb.product_id, pa.name, pb.name
HAVING COUNT(*) >= 10
ORDER BY orders_together DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- Q7. Top 10 products by revenue and their share of total revenue
-- ---------------------------------------------------------------------
SELECT p.name,
       cat.name                                                      AS category,
       SUM(oi.quantity)                                              AS units_sold,
       SUM(oi.quantity * oi.unit_price)                              AS revenue,
       ROUND(100 * SUM(oi.quantity * oi.unit_price)
                 / SUM(SUM(oi.quantity * oi.unit_price)) OVER (), 2) AS share_pct
FROM order_items oi
JOIN orders o       ON o.order_id = oi.order_id AND o.status <> 'CANCELLED'
JOIN products p     ON p.product_id = oi.product_id
JOIN categories cat ON cat.category_id = p.category_id
GROUP BY p.product_id, p.name, cat.name
ORDER BY revenue DESC
LIMIT 10;

-- ---------------------------------------------------------------------
-- Q8. Best-selling product in every category (DENSE_RANK)
-- ---------------------------------------------------------------------
WITH product_sales AS (
    SELECT cat.name AS category, p.name AS product, SUM(oi.quantity) AS units
    FROM order_items oi
    JOIN orders o       ON o.order_id = oi.order_id AND o.status <> 'CANCELLED'
    JOIN products p     ON p.product_id = oi.product_id
    JOIN categories cat ON cat.category_id = p.category_id
    GROUP BY cat.name, p.name
)
SELECT category, product, units
FROM (SELECT ps.*, DENSE_RANK() OVER (PARTITION BY category ORDER BY units DESC) AS rnk
      FROM product_sales ps) ranked
WHERE rnk = 1
ORDER BY units DESC;

-- ---------------------------------------------------------------------
-- Q9. Revenue and cancellation rate by category
-- ---------------------------------------------------------------------
SELECT cat.name                                                         AS category,
       COUNT(DISTINCT o.order_id)                                       AS orders,
       SUM(CASE WHEN o.status <> 'CANCELLED' THEN oi.quantity * oi.unit_price ELSE 0 END) AS revenue,
       ROUND(100 * COUNT(DISTINCT CASE WHEN o.status = 'CANCELLED' THEN o.order_id END)
                 / COUNT(DISTINCT o.order_id), 1)                       AS cancel_rate_pct
FROM order_items oi
JOIN orders o       ON o.order_id = oi.order_id
JOIN products p     ON p.product_id = oi.product_id
JOIN categories cat ON cat.category_id = p.category_id
GROUP BY cat.name
ORDER BY revenue DESC;

-- ---------------------------------------------------------------------
-- Q10. Monthly cohort retention: of customers whose first order was in
--      month X, how many ordered again 1, 2 and 3 months later
-- ---------------------------------------------------------------------
WITH first_orders AS (
    SELECT customer_id, MIN(order_date) AS first_date
    FROM orders
    WHERE status <> 'CANCELLED'
    GROUP BY customer_id
),
activity AS (
    SELECT DISTINCT f.customer_id,
           DATE_FORMAT(f.first_date, '%Y-%m') AS cohort,
           TIMESTAMPDIFF(MONTH, DATE_FORMAT(f.first_date, '%Y-%m-01'),
                                DATE_FORMAT(o.order_date, '%Y-%m-01')) AS month_no
    FROM first_orders f
    JOIN orders o ON o.customer_id = f.customer_id AND o.status <> 'CANCELLED'
)
SELECT cohort,
       COUNT(DISTINCT customer_id)                                                    AS cohort_size,
       ROUND(100 * COUNT(DISTINCT CASE WHEN month_no = 1 THEN customer_id END)
                 / COUNT(DISTINCT customer_id), 1)                                    AS month_1_pct,
       ROUND(100 * COUNT(DISTINCT CASE WHEN month_no = 2 THEN customer_id END)
                 / COUNT(DISTINCT customer_id), 1)                                    AS month_2_pct,
       ROUND(100 * COUNT(DISTINCT CASE WHEN month_no = 3 THEN customer_id END)
                 / COUNT(DISTINCT customer_id), 1)                                    AS month_3_pct
FROM activity
WHERE cohort >= '2025-01'
GROUP BY cohort
ORDER BY cohort;

-- ---------------------------------------------------------------------
-- Q11. Customers who spent more than the average customer (subquery)
-- ---------------------------------------------------------------------
SELECT c.customer_id,
       CONCAT(c.first_name, ' ', c.last_name) AS customer,
       c.city,
       SUM(t.order_total)                     AS total_spent
FROM customers c
JOIN v_order_totals t ON t.customer_id = c.customer_id AND t.status <> 'CANCELLED'
GROUP BY c.customer_id, c.first_name, c.last_name, c.city
HAVING SUM(t.order_total) > (
    SELECT AVG(customer_total)
    FROM (SELECT SUM(order_total) AS customer_total
          FROM v_order_totals
          WHERE status <> 'CANCELLED'
          GROUP BY customer_id) per_customer
)
ORDER BY total_spent DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q12. Customers who signed up but never ordered (LEFT JOIN ... IS NULL)
-- ---------------------------------------------------------------------
SELECT c.customer_id,
       CONCAT(c.first_name, ' ', c.last_name) AS customer,
       c.email,
       c.signup_date,
       DATEDIFF('2025-12-31', c.signup_date)  AS days_since_signup
FROM customers c
LEFT JOIN orders o ON o.customer_id = c.customer_id
WHERE o.order_id IS NULL
ORDER BY c.signup_date;

-- ---------------------------------------------------------------------
-- Q13. Customer segments by lifetime value (NTILE quartiles + CASE)
-- ---------------------------------------------------------------------
WITH clv AS (
    SELECT customer_id,
           COUNT(*)          AS orders,
           SUM(order_total)  AS lifetime_value
    FROM v_order_totals
    WHERE status <> 'CANCELLED'
    GROUP BY customer_id
),
quartiles AS (
    SELECT clv.*, NTILE(4) OVER (ORDER BY lifetime_value DESC) AS quartile
    FROM clv
)
SELECT CASE quartile WHEN 1 THEN 'Platinum' WHEN 2 THEN 'Gold'
                     WHEN 3 THEN 'Silver'   ELSE 'Bronze' END AS segment,
       COUNT(*)                         AS customers,
       ROUND(AVG(orders), 1)            AS avg_orders,
       ROUND(AVG(lifetime_value), 2)    AS avg_lifetime_value,
       SUM(lifetime_value)              AS segment_revenue,
       ROUND(100 * SUM(lifetime_value) / SUM(SUM(lifetime_value)) OVER (), 1) AS revenue_share_pct
FROM quartiles
GROUP BY quartile
ORDER BY quartile;

-- ---------------------------------------------------------------------
-- Q14. Average gap between a customer's orders (LAG per customer)
-- ---------------------------------------------------------------------
WITH gaps AS (
    SELECT customer_id,
           DATEDIFF(order_date, LAG(order_date) OVER (PARTITION BY customer_id ORDER BY order_date)) AS gap_days
    FROM orders
    WHERE status <> 'CANCELLED'
)
SELECT ROUND(AVG(gap_days), 1) AS avg_days_between_orders,
       MIN(gap_days)           AS shortest_gap,
       MAX(gap_days)           AS longest_gap
FROM gaps
WHERE gap_days IS NOT NULL;

-- ---------------------------------------------------------------------
-- Q15. Payment methods: share of orders and failure rate
-- ---------------------------------------------------------------------
SELECT method,
       COUNT(DISTINCT order_id)                                               AS orders,
       ROUND(100 * COUNT(DISTINCT order_id)
                 / SUM(COUNT(DISTINCT order_id)) OVER (), 1)                  AS share_pct,
       SUM(status = 'FAILED')                                                 AS failed_attempts,
       ROUND(100 * SUM(status = 'FAILED') / COUNT(*), 1)                      AS failure_rate_pct,
       SUM(CASE WHEN status = 'SUCCESS' THEN amount ELSE 0 END)               AS collected
FROM payments
GROUP BY method
ORDER BY orders DESC;

-- ---------------------------------------------------------------------
-- Q16. Poorly rated products with enough reviews to trust (HAVING)
-- ---------------------------------------------------------------------
SELECT p.name,
       cat.name                 AS category,
       COUNT(*)                 AS reviews,
       ROUND(AVG(r.rating), 2)  AS avg_rating,
       SUM(r.rating <= 2)       AS bad_reviews
FROM reviews r
JOIN products p     ON p.product_id = r.product_id
JOIN categories cat ON cat.category_id = p.category_id
GROUP BY p.product_id, p.name, cat.name
HAVING COUNT(*) >= 15 AND AVG(r.rating) < 3
ORDER BY avg_rating;

-- ---------------------------------------------------------------------
-- Q17. Does rating affect sales? Units sold by rating band
-- ---------------------------------------------------------------------
WITH product_rating AS (
    SELECT product_id, AVG(rating) AS avg_rating
    FROM reviews
    GROUP BY product_id
),
product_units AS (
    SELECT oi.product_id, SUM(oi.quantity) AS units
    FROM order_items oi
    JOIN orders o ON o.order_id = oi.order_id AND o.status <> 'CANCELLED'
    GROUP BY oi.product_id
)
SELECT CASE WHEN pr.avg_rating >= 4   THEN '4.0 - 5.0'
            WHEN pr.avg_rating >= 3   THEN '3.0 - 3.9'
            ELSE                           'below 3.0' END AS rating_band,
       COUNT(*)                     AS products,
       ROUND(AVG(pu.units), 1)      AS avg_units_per_product
FROM product_rating pr
JOIN product_units pu ON pu.product_id = pr.product_id
GROUP BY rating_band
ORDER BY MIN(pr.avg_rating) DESC;

-- ---------------------------------------------------------------------
-- Q18. Revenue by city, ranked within each state
-- ---------------------------------------------------------------------
SELECT c.state,
       c.city,
       COUNT(DISTINCT c.customer_id)                                       AS customers,
       SUM(t.order_total)                                                  AS revenue,
       RANK() OVER (PARTITION BY c.state ORDER BY SUM(t.order_total) DESC) AS rank_in_state
FROM customers c
JOIN v_order_totals t ON t.customer_id = c.customer_id AND t.status <> 'CANCELLED'
GROUP BY c.state, c.city
ORDER BY c.state, rank_in_state;

-- ---------------------------------------------------------------------
-- Q19. Restock alert: low-stock products that sold well in the last 90 days
-- ---------------------------------------------------------------------
SELECT p.product_id,
       p.name,
       p.stock,
       SUM(oi.quantity)                          AS sold_last_90_days,
       ROUND(p.stock / (SUM(oi.quantity) / 90))  AS days_of_stock_left
FROM products p
JOIN order_items oi ON oi.product_id = p.product_id
JOIN orders o       ON o.order_id = oi.order_id
WHERE o.status <> 'CANCELLED'
  AND o.order_date >= (SELECT MAX(order_date) FROM orders) - INTERVAL 90 DAY
  AND p.is_active = TRUE
GROUP BY p.product_id, p.name, p.stock
HAVING days_of_stock_left < 30
ORDER BY days_of_stock_left;

-- ---------------------------------------------------------------------
-- Q20. When do people shop? Orders and revenue by day of week and hour band
-- ---------------------------------------------------------------------
SELECT DAYNAME(order_date)                                    AS day_of_week,
       SUM(HOUR(order_date) BETWEEN 6 AND 11)                 AS morning,
       SUM(HOUR(order_date) BETWEEN 12 AND 17)                AS afternoon,
       SUM(HOUR(order_date) BETWEEN 18 AND 23)                AS evening,
       SUM(HOUR(order_date) BETWEEN 0 AND 5)                  AS night,
       COUNT(*)                                               AS total_orders,
       SUM(order_total)                                       AS revenue
FROM v_order_totals
WHERE status <> 'CANCELLED'
GROUP BY DAYOFWEEK(order_date), DAYNAME(order_date)
ORDER BY DAYOFWEEK(order_date);
