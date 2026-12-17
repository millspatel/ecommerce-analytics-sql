-- =====================================================================
-- E-commerce Analytics Database : schema
-- MySQL 8.0+
-- Normalized to 3NF: categories are a separate table, order lines are
-- separate from orders, and prices on order_items are copied at the time
-- of purchase so later price changes don't rewrite history.
-- =====================================================================

DROP DATABASE IF EXISTS ecommerce_analytics;
CREATE DATABASE ecommerce_analytics CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE ecommerce_analytics;

CREATE TABLE customers (
    customer_id  INT UNSIGNED  AUTO_INCREMENT PRIMARY KEY,
    first_name   VARCHAR(50)   NOT NULL,
    last_name    VARCHAR(50)   NOT NULL,
    email        VARCHAR(120)  NOT NULL,
    phone        CHAR(10)      NOT NULL,
    city         VARCHAR(60)   NOT NULL,
    state        VARCHAR(60)   NOT NULL,
    signup_date  DATE          NOT NULL,
    CONSTRAINT uq_customers_email UNIQUE (email),
    CONSTRAINT chk_customers_phone CHECK (phone REGEXP '^[6-9][0-9]{9}$')
);

CREATE TABLE categories (
    category_id  TINYINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    name         VARCHAR(60) NOT NULL,
    CONSTRAINT uq_categories_name UNIQUE (name)
);

CREATE TABLE products (
    product_id   INT UNSIGNED  AUTO_INCREMENT PRIMARY KEY,
    name         VARCHAR(120)  NOT NULL,
    category_id  TINYINT UNSIGNED NOT NULL,
    price        DECIMAL(10,2) NOT NULL,
    stock        INT           NOT NULL DEFAULT 0,
    is_active    BOOLEAN       NOT NULL DEFAULT TRUE,
    CONSTRAINT fk_products_category FOREIGN KEY (category_id) REFERENCES categories (category_id),
    CONSTRAINT chk_products_price CHECK (price > 0),
    CONSTRAINT chk_products_stock CHECK (stock >= 0)
);

CREATE TABLE orders (
    order_id     INT UNSIGNED  AUTO_INCREMENT PRIMARY KEY,
    customer_id  INT UNSIGNED  NOT NULL,
    order_date   DATETIME      NOT NULL,
    status       ENUM('PLACED','SHIPPED','DELIVERED','CANCELLED') NOT NULL DEFAULT 'PLACED',
    CONSTRAINT fk_orders_customer FOREIGN KEY (customer_id) REFERENCES customers (customer_id)
);

CREATE TABLE order_items (
    order_id     INT UNSIGNED  NOT NULL,
    product_id   INT UNSIGNED  NOT NULL,
    quantity     SMALLINT UNSIGNED NOT NULL,
    unit_price   DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (order_id, product_id),                       -- composite key
    CONSTRAINT fk_items_order   FOREIGN KEY (order_id)   REFERENCES orders (order_id) ON DELETE CASCADE,
    CONSTRAINT fk_items_product FOREIGN KEY (product_id) REFERENCES products (product_id),
    CONSTRAINT chk_items_quantity CHECK (quantity BETWEEN 1 AND 20),
    CONSTRAINT chk_items_price    CHECK (unit_price > 0)
);

CREATE TABLE payments (
    payment_id   INT UNSIGNED  AUTO_INCREMENT PRIMARY KEY,
    order_id     INT UNSIGNED  NOT NULL,
    method       ENUM('UPI','CARD','NETBANKING','WALLET','COD') NOT NULL,
    amount       DECIMAL(12,2) NOT NULL,
    status       ENUM('SUCCESS','FAILED','REFUNDED') NOT NULL,
    paid_at      DATETIME      NOT NULL,
    CONSTRAINT fk_payments_order FOREIGN KEY (order_id) REFERENCES orders (order_id) ON DELETE CASCADE,
    CONSTRAINT chk_payments_amount CHECK (amount > 0)
);

CREATE TABLE reviews (
    review_id    INT UNSIGNED  AUTO_INCREMENT PRIMARY KEY,
    customer_id  INT UNSIGNED  NOT NULL,
    product_id   INT UNSIGNED  NOT NULL,
    rating       TINYINT UNSIGNED NOT NULL,
    comment      VARCHAR(255),
    review_date  DATE          NOT NULL,
    INDEX idx_reviews_product (product_id),                   -- named index for the FK
    CONSTRAINT fk_reviews_customer FOREIGN KEY (customer_id) REFERENCES customers (customer_id),
    CONSTRAINT fk_reviews_product  FOREIGN KEY (product_id)  REFERENCES products (product_id),
    CONSTRAINT uq_reviews_customer_product UNIQUE (customer_id, product_id),  -- one review per product per customer
    CONSTRAINT chk_reviews_rating CHECK (rating BETWEEN 1 AND 5)
);

-- Order value in one place, so every report counts revenue the same way.
CREATE VIEW v_order_totals AS
SELECT o.order_id,
       o.customer_id,
       o.order_date,
       o.status,
       SUM(oi.quantity * oi.unit_price) AS order_total,
       SUM(oi.quantity)                 AS units
FROM orders o
JOIN order_items oi ON oi.order_id = o.order_id
GROUP BY o.order_id, o.customer_id, o.order_date, o.status;
