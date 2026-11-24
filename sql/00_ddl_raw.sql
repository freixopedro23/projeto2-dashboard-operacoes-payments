DROP TABLE IF EXISTS raw.raw_customers CASCADE;
DROP TABLE IF EXISTS raw.raw_order_items CASCADE;
DROP TABLE IF EXISTS raw.raw_order_payments CASCADE;
DROP TABLE IF EXISTS raw.raw_orders CASCADE;
DROP TABLE IF EXISTS raw.raw_sellers CASCADE;

CREATE TABLE raw.raw_customers (
	customer_id TEXT,
	customer_unique_id TEXT,
	customer_zip_code_prefix TEXT,
	customer_city TEXT,
	customer_state TEXT
);

CREATE TABLE raw.raw_order_items (
	order_id TEXT,
	order_item_id TEXT,
	product_id TEXT,
	seller_id TEXT,
	shipping_limit_date TEXT,
	price TEXT,
	freight_value TEXT
);

CREATE TABLE raw.raw_order_payments (
	order_id TEXT,
	payment_sequential TEXT,
	payment_type TEXT,
	payment_installments TEXT,
	payment_value TEXT
);

CREATE TABLE raw.raw_orders (
	order_id TEXT,
	customer_id TEXT,
	order_status TEXT,
	order_purchase_timestamp TEXT,
	order_approved_at TEXT,
	order_delivered_carrier_date TEXT,
	order_delivered_customer_date TEXT,
	order_estimated_delivery_date TEXT
);

CREATE TABLE raw.raw_sellers (
	seller_id TEXT,
	seller_zip_code_prefix TEXT,
	seller_city TEXT,
	seller_state TEXT
);