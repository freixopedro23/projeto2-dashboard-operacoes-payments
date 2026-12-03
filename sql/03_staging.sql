-- ===============================================
-- CRIAÇÃO DAS VIEWS DE STAGING
-- ===============================================

-- Criação das views de staging com tipos de dados apropriados e chaves primárias

-- View de staging para clientes

CREATE OR REPLACE VIEW stg.stg_customers AS
    SELECT
        customer_id,
        customer_unique_id,
        customer_zip_code_prefix,
        customer_city,
        customer_state
    FROM stg.stg_customers;

-- View de staging para itens de pedidos

CREATE OR REPLACE VIEW stg.stg_order_items AS
    SELECT
        order_id,
        order_item_id,
        product_id,
        seller_id,
        shipping_limit_date,
        price,
        freight_value
    FROM stg.stg_order_items;

-- View de staging para itens de pedidos

CREATE OR REPLACE VIEW stg.stg_order_items AS
    SELECT
        order_id,
        order_item_id,
        product_id,
        seller_id,
        shipping_limit_date,
        price,
        freight_value
    FROM stg.stg_order_items;

-- View de staging para pagamentos de pedidos

CREATE OR REPLACE VIEW stg.stg_order_payments AS
    SELECT
        order_id,
        payment_sequential,
        payment_type,
        payment_installments,
        payment_value
    FROM stg.stg_order_payments;

-- View de staging para pedidos

CREATE OR REPLACE VIEW stg.stg_orders AS
    SELECT
        order_id,
        customer_id,
        order_status,
        order_purchase_timestamp,
        order_approved_at,
        order_delivered_carrier_date,
        order_delivered_customer_date,
        order_estimated_delivery_date
    FROM stg.stg_orders;

-- View de staging para vendedores

CREATE OR REPLACE VIEW stg.stg_sellers AS
    SELECT
        seller_id,
        seller_zip_code_prefix,
        seller_city,
        seller_state
    FROM stg.stg_sellers;