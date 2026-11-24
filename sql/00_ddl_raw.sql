DROP TABLE IF EXISTS raw.RAW_CUSTOMERS CASCADE;
DROP TABLE IF EXISTS raw.RAW_ORDER_ITEMS CASCADE;
DROP TABLE IF EXISTS raw.RAW_ORDER_PAYMENTS CASCADE;
DROP TABLE IF EXISTS raw.RAW_ORDERS CASCADE;
DROP TABLE IF EXISTS raw.RAW_SELLERS CASCADE;

CREATE TABLE raw.RAW_CUSTOMERS (
	customer_id TEXT,
	customer_unique_id TEXT,
	customer_zip_code_prefix TEXT,
	customer_city TEXT,
	customer_state TEXT
);

CREATE TABLE raw.RAW_ORDER_ITEMS (
	order_id TEXT,
	order_item_id TEXT,
	product_id TEXT,
	seller_id TEXT,
	shipping_limit_date TEXT,
	price TEXT,
	freight_value TEXT
);

CREATE TABLE raw.RAW_ORDER_PAYMENTS (
	order_id TEXT,
	payment_sequential TEXT,
	payment_type TEXT,
	payment_installments TEXT,
	payment_value TEXT
);

CREATE TABLE raw.RAW_ORDERS (
	order_id TEXT,
	customer_id TEXT,
	order_status TEXT,
	order_purchase_timestamp TEXT,
	order_approved_at TEXT,
	order_delivered_carrier_date TEXT,
	order_delivered_customer_date TEXT,
	order_estimated_delivery_date TEXT
);

CREATE TABLE raw.RAW_SELLERS (
	seller_id TEXT,
	seller_zip_code_prefix TEXT,
	seller_city TEXT,
	seller_state TEXT
);