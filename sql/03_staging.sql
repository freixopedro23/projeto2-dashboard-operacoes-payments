-- ========================================================================================================
-- CRIAÇÃO DAS TABELAS DE STAGING
-- ========================================================================================================

-- Criando o Schema de staging
CREATE SCHEMA IF NOT EXISTS stg;

-- Criação das tabelas de staging com tipos de dados apropriados e chaves primárias
DROP TABLE IF EXISTS stg.clientes CASCADE;
DROP TABLE IF EXISTS stg.itens_pedido CASCADE;
DROP TABLE IF EXISTS stg.pagamentos CASCADE;
DROP TABLE IF EXISTS stg.pagamentos_pedido CASCADE;
DROP TABLE IF EXISTS stg.pedidos CASCADE;
DROP TABLE IF EXISTS stg.uf_regiao CASCADE;
DROP TABLE IF EXISTS stg.vendedores CASCADE;

-- Criando tabela para as regiões dos clientes
CREATE TABLE stg.uf_regiao (
    sg_uf CHAR(2) NOT NULL,
    ds_regiao VARCHAR(2) NOT NULL
)
;

ANALYZE stg.uf_regiao;

ALTER TABLE stg.uf_regiao
    ADD CONSTRAINT pk_uf_regiao PRIMARY KEY (sg_uf);

INSERT INTO stg.uf_regiao (sg_uf, ds_regiao) VALUES
    ('AC', 'N'),
    ('AL', 'NE'),
    ('AP', 'N'),
    ('AM', 'N'),
    ('BA', 'NE'),
    ('CE', 'NE'),
    ('DF', 'CO'),
    ('ES', 'SE'),
    ('GO', 'CO'),
    ('MA', 'NE'),
    ('MT', 'CO'),
    ('MS', 'CO'),
    ('MG', 'SE'),
    ('PA', 'N'),
    ('PB', 'NE'),
    ('PR', 'S'),
    ('PE', 'NE'),
    ('PI', 'NE'),
    ('RJ', 'SE'),
    ('RN', 'NE'),
    ('RS', 'S'),
    ('RO', 'N'),
    ('RR', 'N'),
    ('SC', 'S'),
    ('SP', 'SE'),
    ('SE', 'NE'),
    ('TO', 'N')
;

-- Criando a tabela para os pedidos
CREATE TABLE stg.pedidos AS
    SELECT
        order_id AS id_pedido,
        customer_id AS id_cliente,
        order_status AS st_pedido,
        (CASE
            WHEN order_status = 'delivered' THEN 'finalizado'
            WHEN order_status = 'shipped' THEN 'em andamento'
            WHEN order_status = 'canceled' THEN 'cancelado/indisponível'
            WHEN order_status = 'invoiced' THEN 'em andamento'
            WHEN order_status = 'processing' THEN 'em andamento'
            WHEN order_status = 'unavailable' THEN 'cancelado/indisponível'
            WHEN order_status = 'created' THEN 'em andamento'
            WHEN order_status = 'approved' THEN 'em andamento'
            ELSE 'outro'
        END) AS ds_grupo_pedido,
        order_purchase_timestamp::TIMESTAMP AS dt_pedido,
        order_approved_at::TIMESTAMP AS dt_aprovacao,
        order_delivered_carrier_date::TIMESTAMP AS dt_entrega_transportadora,
        order_delivered_customer_date::TIMESTAMP AS dt_entrega_cliente,
        order_estimated_delivery_date::DATE AS dt_entrega_prevista,
        DATE_TRUNC('month', order_purchase_timestamp::DATE)::DATE AS dt_mes_pedido,
        (CASE
            WHEN order_approved_at IS NOT NULL OR order_status = 'delivered' THEN TRUE
            ELSE FALSE
        END) AS fl_aprovado,
        ROUND((EXTRACT(EPOCH FROM (order_approved_at::TIMESTAMP - order_purchase_timestamp::TIMESTAMP))::NUMERIC(10,2) / 86400.0)::NUMERIC, 4) AS nr_dias_aprovacao,
        ROUND((EXTRACT(EPOCH FROM (order_delivered_carrier_date::TIMESTAMP - order_purchase_timestamp::TIMESTAMP))::NUMERIC(10,2) / 86400.0)::NUMERIC, 4) AS nr_dias_envio,
        ROUND((EXTRACT(EPOCH FROM (order_delivered_customer_date::TIMESTAMP - order_delivered_carrier_date::TIMESTAMP))::NUMERIC(10,2) / 86400.0)::NUMERIC, 4) AS nr_dias_entrega_envio,
        ROUND((EXTRACT(EPOCH FROM (order_delivered_customer_date::TIMESTAMP - order_purchase_timestamp::TIMESTAMP))::NUMERIC(10,2) / 86400.0)::NUMERIC, 4) AS nr_dias_entrega_compra,
        (order_delivered_customer_date::DATE - order_estimated_delivery_date::DATE)::INTEGER AS nr_dias_previsto_entrega,
        CASE
            WHEN order_approved_at::TIMESTAMP > order_delivered_carrier_date::TIMESTAMP THEN TRUE
            ELSE FALSE
        END AS fl_aprovacao_registrada_depois,
        CASE
            WHEN order_purchase_timestamp::TIMESTAMP > order_delivered_carrier_date::TIMESTAMP
                OR order_delivered_carrier_date::TIMESTAMP > order_delivered_customer_date::TIMESTAMP THEN TRUE
            ELSE FALSE
        END AS fl_etapa_inconsistente,
        CASE
            WHEN order_delivered_customer_date::DATE > order_estimated_delivery_date::DATE THEN TRUE
            ELSE FALSE
        END AS fl_entregue_com_atraso 
    FROM raw.raw_orders
    WHERE order_purchase_timestamp::TIMESTAMP >= '2017-01-01' AND order_purchase_timestamp::TIMESTAMP < '2018-09-01'
;

ANALYZE stg.pedidos;

ALTER TABLE stg.pedidos 
    ADD CONSTRAINT pk_pedidos PRIMARY KEY (id_pedido);

-- Criando a tabela de clientes
CREATE TABLE stg.clientes AS
    SELECT
        c.customer_id AS id_cliente,
        c.customer_unique_id AS id_cliente_unico,
        c.customer_zip_code_prefix AS nr_cep_prefixo,
        LOWER(TRIM(c.customer_city)) AS ds_cidade_cliente,
        UPPER(c.customer_state) AS sg_uf_cliente,
        uf.ds_regiao AS ds_regiao_cliente
    FROM raw.raw_customers c
    INNER JOIN stg.uf_regiao AS uf 
    ON UPPER(c.customer_state) = uf.sg_uf
;

ANALYZE stg.clientes;

ALTER TABLE stg.clientes
    ADD CONSTRAINT pk_clientes PRIMARY KEY (id_cliente);

-- Criando a tabela para os itens dos pedidos
CREATE TABLE stg.itens_pedido AS
    SELECT
        order_id AS id_pedido,
        order_item_id::int AS id_item,
        product_id AS id_produto,
        seller_id AS id_vendedor,
        shipping_limit_date::TIMESTAMP AS dt_limite_envio,
        price::numeric(10, 2) AS vl_preco,
        freight_value::numeric(10, 2) AS vl_frete
    FROM raw.raw_order_items oi
    INNER JOIN stg.pedidos o
        ON o.id_pedido = oi.order_id
;

ANALYZE stg.itens_pedido;

ALTER TABLE stg.itens_pedido
    ADD CONSTRAINT pk_itens_pedido PRIMARY KEY (id_pedido, id_item);


-- Criando a tabela para os pagamentos (separado por meio de pagamento)
CREATE TABLE stg.pagamentos AS
    SELECT
        p.order_id AS id_pedido,
        p.payment_sequential::int AS nr_sequencial_pagamento,
        p.payment_type AS ds_tipo_pagamento,
        CASE
            WHEN p.payment_installments::int >= 1 THEN p.payment_installments::int
            ELSE 1
        END AS qt_parcelas,
        CASE
            WHEN p.payment_installments::int >= 1 THEN FALSE
            ELSE TRUE
        END AS fl_parcelas_corrigida,
        p.payment_value::numeric(10, 2) AS vl_pagamento,
        CASE
            WHEN p.payment_value::numeric(10, 2) = 0 THEN TRUE
            ELSE FALSE
        END AS fl_pagamento_zero
    FROM raw.raw_order_payments p
    INNER JOIN stg.pedidos o
        ON o.id_pedido = p.order_id
;

ANALYZE stg.pagamentos;

ALTER TABLE stg.pagamentos
    ADD CONSTRAINT pk_pagamentos PRIMARY KEY (id_pedido, nr_sequencial_pagamento);

-- Criando a tabela de pagamento por pedido
CREATE TABLE stg.pagamentos_pedido AS
    WITH por_forma AS (
        SELECT
            id_pedido,
            ds_tipo_pagamento,
            COUNT(*) AS qt_pagamentos,
            SUM(vl_pagamento) AS vl_pagamento,
            MAX(qt_parcelas) AS qt_parcelas
        FROM stg.pagamentos
        GROUP BY id_pedido, ds_tipo_pagamento
    ),
    pagamentos_por_pedido AS (
        SELECT
            id_pedido,
            SUM(vl_pagamento) AS vl_pagamento_total,
            SUM(qt_pagamentos) AS qt_pagamentos,
            MAX(qt_parcelas) AS qt_parcelas,
            (ARRAY_AGG(ds_tipo_pagamento ORDER BY vl_pagamento DESC, ds_tipo_pagamento))[1] AS ds_tipo_pagamento_principal,
            STRING_AGG(DISTINCT ds_tipo_pagamento, ' + ' ORDER BY ds_tipo_pagamento) AS ds_formas_pagamento
        FROM por_forma
        GROUP BY id_pedido
    )
    SELECT
        id_pedido,
        qt_parcelas,
        qt_pagamentos,
        ds_tipo_pagamento_principal,
        ds_formas_pagamento,
        vl_pagamento_total
    FROM pagamentos_por_pedido pp
;

ANALYZE stg.pagamentos_pedido;

ALTER TABLE stg.pagamentos_pedido
    ADD CONSTRAINT pk_pagamentos_pedido PRIMARY KEY (id_pedido);

-- Criando tabela de vendedores
CREATE TABLE stg.vendedores AS 
    SELECT
        s.seller_id AS id_vendedor,
        s.seller_zip_code_prefix AS nr_cep_prefixo,
        LOWER(TRIM(s.seller_city)) AS ds_cidade_vendedor,
        UPPER(s.seller_state) AS sg_uf_vendedor,
        uf.ds_regiao AS ds_regiao_vendedor
    FROM raw.raw_sellers s
    INNER JOIN stg.uf_regiao AS uf
    ON UPPER(s.seller_state) = uf.sg_uf
;

ANALYZE stg.vendedores;

ALTER TABLE stg.vendedores
    ADD CONSTRAINT pk_vendedores PRIMARY KEY (id_vendedor);


-- ==========================================================
-- CONFERÊNCIAS DA STAGING
-- ==========================================================

-- C1. Pedidos no período (esperado: 99.092)
SELECT COUNT(*) AS pedidos FROM stg.pedidos;

-- Resposta: 99.092

-- C2. Taxa de aprovação (esperado: 0,9988 = 99,88%)
SELECT ROUND(AVG(fl_aprovado::int), 4) AS taxa_aprovacao FROM stg.pedidos;

-- Resposta: 0.9988

-- C3. Parcelas corrigidas (esperado: 2)
SELECT SUM(fl_parcelas_corrigida::int) AS parcelas_corrigidas FROM stg.pagamentos;

-- Resposta: 2

-- C4. Pedidos sem pagamento (esperado: 0)
SELECT COUNT(*) AS pedidos_sem_pagamento
FROM stg.pedidos p
WHERE NOT EXISTS (
    SELECT 1 FROM stg.pagamentos_pedido pp WHERE pp.id_pedido = p.id_pedido
);

-- Resposta: 0

-- C5. Mesmo valor nas três camadas (esperado: os três iguais)
SELECT
    (SELECT SUM(r.payment_value::numeric)
       FROM raw.raw_order_payments r
       JOIN stg.pedidos s ON s.id_pedido = r.order_id)      AS soma_raw,
    (SELECT SUM(vl_pagamento) FROM stg.pagamentos)          AS soma_pagamentos,
    (SELECT SUM(vl_pagamento_total) FROM stg.pagamentos_pedido) AS soma_por_pedido;

-- Respostas: 15944480.57 / 15944480.57 / 15944480.57

-- C6. O join com uf_regiao não perdeu ninguém (esperado: raw = stg nos dois pares)
SELECT
    (SELECT COUNT(*) FROM raw.raw_customers) AS clientes_raw,
    (SELECT COUNT(*) FROM stg.clientes)      AS clientes_stg,
    (SELECT COUNT(*) FROM raw.raw_sellers)   AS vendedores_raw,
    (SELECT COUNT(*) FROM stg.vendedores)    AS vendedores_stg;

-- Respostas: 99441 / 99441 / 3095 / 3095

-- C7. Flags de datas:
SELECT
    SUM(fl_aprovacao_registrada_depois::int) AS aprovacao_registrada_depois,
    SUM(fl_etapa_inconsistente::int)         AS etapa_inconsistente,
    SUM(fl_entregue_com_atraso::int)         AS entregue_com_atraso
FROM stg.pedidos;

-- Respostas: 1.359 / 185 / 6.532

-- C8. Atraso coerente nas duas colunas (esperado: iguais)
SELECT
    COUNT(*) FILTER (WHERE nr_dias_previsto_entrega > 0) AS atraso_pela_duracao,
    SUM(fl_entregue_com_atraso::int)                     AS atraso_pela_flag
FROM stg.pedidos;

-- Respostas: 6532 / 6532