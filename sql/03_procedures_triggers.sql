-- =====================================================================
-- E-commerce Analytics Database : triggers and stored procedures
-- Run after 02_seed_data.sql.
-- =====================================================================

USE ecommerce_analytics;

DROP TRIGGER IF EXISTS trg_order_items_before_insert;
DROP TRIGGER IF EXISTS trg_order_items_after_insert;
DROP TRIGGER IF EXISTS trg_orders_before_update;
DROP TRIGGER IF EXISTS trg_orders_after_update;
DROP TRIGGER IF EXISTS trg_reviews_before_insert;
DROP PROCEDURE IF EXISTS sp_place_order;
DROP PROCEDURE IF EXISTS sp_cancel_order;
DROP PROCEDURE IF EXISTS sp_customer_summary;
DROP PROCEDURE IF EXISTS sp_monthly_report;

DELIMITER $$

-- ---------------------------------------------------------------------
-- TRIGGERS
-- ---------------------------------------------------------------------

-- 1. Block an order line if the product is discontinued or out of stock,
--    and always charge the current catalogue price.
CREATE TRIGGER trg_order_items_before_insert
BEFORE INSERT ON order_items
FOR EACH ROW
BEGIN
    DECLARE v_stock  INT;
    DECLARE v_active BOOLEAN;
    DECLARE v_price  DECIMAL(10,2);

    SELECT stock, is_active, price
      INTO v_stock, v_active, v_price
      FROM products
     WHERE product_id = NEW.product_id
       FOR UPDATE;

    IF v_active IS NULL OR v_active = FALSE THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product is not available for sale';
    END IF;

    IF v_stock < NEW.quantity THEN
        SET @msg = CONCAT('Not enough stock for product ', NEW.product_id, ': only ', v_stock, ' left');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = @msg;
    END IF;

    SET NEW.unit_price = v_price;
END$$

-- 2. Take the sold quantity out of stock.
CREATE TRIGGER trg_order_items_after_insert
AFTER INSERT ON order_items
FOR EACH ROW
BEGIN
    UPDATE products SET stock = stock - NEW.quantity WHERE product_id = NEW.product_id;
END$$

-- 3. Delivered orders cannot be cancelled, and a cancelled order stays cancelled.
CREATE TRIGGER trg_orders_before_update
BEFORE UPDATE ON orders
FOR EACH ROW
BEGIN
    IF OLD.status = 'DELIVERED' AND NEW.status = 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A delivered order cannot be cancelled';
    END IF;
    IF OLD.status = 'CANCELLED' AND NEW.status <> 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A cancelled order cannot be reopened';
    END IF;
END$$

-- 4. When an order is cancelled, put its items back in stock.
CREATE TRIGGER trg_orders_after_update
AFTER UPDATE ON orders
FOR EACH ROW
BEGIN
    IF NEW.status = 'CANCELLED' AND OLD.status <> 'CANCELLED' THEN
        UPDATE products p
        JOIN order_items oi ON oi.product_id = p.product_id
           SET p.stock = p.stock + oi.quantity
         WHERE oi.order_id = NEW.order_id;
    END IF;
END$$

-- 5. Only customers who actually received a product may review it.
CREATE TRIGGER trg_reviews_before_insert
BEFORE INSERT ON reviews
FOR EACH ROW
BEGIN
    IF NOT EXISTS (
        SELECT 1
          FROM orders o
          JOIN order_items oi ON oi.order_id = o.order_id
         WHERE o.customer_id = NEW.customer_id
           AND oi.product_id = NEW.product_id
           AND o.status = 'DELIVERED'
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only customers who received this product can review it';
    END IF;
END$$

-- ---------------------------------------------------------------------
-- STORED PROCEDURES
-- ---------------------------------------------------------------------

-- Place an order in one transaction: order row, every line, and the payment.
-- Items are passed as JSON: '[{"product_id": 7, "qty": 1}, {"product_id": 8, "qty": 2}]'
-- If any line fails (bad product, not enough stock) the whole order is rolled back.
CREATE PROCEDURE sp_place_order(
    IN  p_customer_id INT UNSIGNED,
    IN  p_items       JSON,
    IN  p_method      VARCHAR(20),
    OUT p_order_id    INT UNSIGNED
)
BEGIN
    DECLARE v_total DECIMAL(12,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_order_id = NULL;
        RESIGNAL;
    END;

    IF JSON_LENGTH(p_items) IS NULL OR JSON_LENGTH(p_items) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An order needs at least one item';
    END IF;

    START TRANSACTION;

    INSERT INTO orders (customer_id, order_date, status)
    VALUES (p_customer_id, NOW(), 'PLACED');
    SET p_order_id = LAST_INSERT_ID();

    -- unit_price is filled in by trg_order_items_before_insert
    INSERT INTO order_items (order_id, product_id, quantity, unit_price)
    SELECT p_order_id, j.product_id, j.qty, 1
      FROM JSON_TABLE(p_items, '$[*]' COLUMNS (
               product_id INT UNSIGNED PATH '$.product_id',
               qty        SMALLINT UNSIGNED PATH '$.qty')) AS j;

    SELECT SUM(quantity * unit_price) INTO v_total
      FROM order_items WHERE order_id = p_order_id;

    IF p_method <> 'COD' THEN
        INSERT INTO payments (order_id, method, amount, status, paid_at)
        VALUES (p_order_id, p_method, v_total, 'SUCCESS', NOW());
    END IF;

    COMMIT;
END$$

-- Cancel an order: the trigger restores stock, and prepaid money is refunded.
CREATE PROCEDURE sp_cancel_order(IN p_order_id INT UNSIGNED)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;
    UPDATE orders SET status = 'CANCELLED' WHERE order_id = p_order_id;
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Order not found or already cancelled';
    END IF;
    UPDATE payments SET status = 'REFUNDED'
     WHERE order_id = p_order_id AND status = 'SUCCESS';
    COMMIT;
END$$

-- One-row profile of a customer: orders, spend, dates and favourite category.
CREATE PROCEDURE sp_customer_summary(IN p_customer_id INT UNSIGNED)
BEGIN
    SELECT c.customer_id,
           CONCAT(c.first_name, ' ', c.last_name)                          AS customer,
           c.city,
           COUNT(t.order_id)                                               AS orders,
           COALESCE(SUM(t.order_total), 0)                                 AS total_spent,
           ROUND(COALESCE(AVG(t.order_total), 0), 2)                       AS avg_order_value,
           DATE(MIN(t.order_date))                                         AS first_order,
           DATE(MAX(t.order_date))                                         AS last_order,
           (SELECT cat.name
              FROM orders o
              JOIN order_items oi ON oi.order_id = o.order_id
              JOIN products p     ON p.product_id = oi.product_id
              JOIN categories cat ON cat.category_id = p.category_id
             WHERE o.customer_id = c.customer_id AND o.status <> 'CANCELLED'
             GROUP BY cat.name
             ORDER BY SUM(oi.quantity * oi.unit_price) DESC
             LIMIT 1)                                                      AS favourite_category
      FROM customers c
      LEFT JOIN v_order_totals t
             ON t.customer_id = c.customer_id AND t.status <> 'CANCELLED'
     WHERE c.customer_id = p_customer_id
     GROUP BY c.customer_id, c.first_name, c.last_name, c.city;
END$$

-- Month-by-month sales for one year with growth over the previous month.
CREATE PROCEDURE sp_monthly_report(IN p_year INT)
BEGIN
    WITH monthly AS (
        SELECT DATE_FORMAT(order_date, '%Y-%m') AS month,
               COUNT(*)                         AS orders,
               COUNT(DISTINCT customer_id)      AS customers,
               SUM(order_total)                 AS revenue
          FROM v_order_totals
         WHERE status <> 'CANCELLED'
         GROUP BY month
    ),
    with_growth AS (
        SELECT month, orders, customers, revenue,
               ROUND(revenue / orders, 2) AS avg_order_value,
               ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY month))
                         / LAG(revenue) OVER (ORDER BY month), 1) AS growth_pct
          FROM monthly
    )
    -- filter after LAG so January still compares with the December before it
    SELECT * FROM with_growth
     WHERE LEFT(month, 4) = p_year
     ORDER BY month;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- Try it
-- ---------------------------------------------------------------------
-- CALL sp_customer_summary(42);
-- CALL sp_monthly_report(2025);
--
-- CALL sp_place_order(42, '[{"product_id": 6, "qty": 1}, {"product_id": 7, "qty": 1}]', 'UPI', @order_id);
-- SELECT @order_id;
-- CALL sp_cancel_order(@order_id);                       -- stock goes back up
--
-- CALL sp_place_order(42, '[{"product_id": 13, "qty": 1}]', 'UPI', @o);   -- error: discontinued
-- CALL sp_place_order(42, '[{"product_id": 6, "qty": 20}]', 'CARD', @o);  -- error: not enough stock
-- INSERT INTO reviews (customer_id, product_id, rating, review_date)
-- VALUES (1, 1, 5, CURDATE());                           -- error unless customer 1 received product 1
