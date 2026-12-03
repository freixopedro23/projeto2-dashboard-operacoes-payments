-- ==========================================================
-- 02_base_estatistica.sql – Base do perfil estatístico (etapa 2)
-- Uma linha por pedido. Regras do docs/perfil.md:
--   período 01/2017 a 08/2018; sem canceled, unavailable e not_defined;
--   forma principal = forma de maior valor no pedido; parcela 0 vira 1.
-- ==========================================================

-- Código feito antes do Staging
/*
WITH por_forma AS (
    -- uma linha por pedido e forma: todos os vouchers do pedido somados
    SELECT
        order_id,
        payment_type,
        SUM(payment_value::numeric) AS valor_forma,
        MAX(CASE WHEN payment_installments::int = 0 THEN 1
                 ELSE payment_installments::int END) AS parcelas_forma
    FROM raw.raw_order_payments
    GROUP BY order_id, payment_type
),
pagamentos_pedido AS (
    -- uma linha por pedido; forma principal = a de maior valor
    -- (ARRAY_AGG ordenado e pega o 1º; payment_type desempata)
    SELECT
        order_id,
        SUM(valor_forma)                                                AS valor_pago,
        MAX(parcelas_forma)                                             AS parcelas,
        (ARRAY_AGG(payment_type ORDER BY valor_forma DESC, payment_type))[1] AS forma_principal
    FROM por_forma
    GROUP BY order_id
),
cliente_regiao AS (
    SELECT
        customer_id,
        UPPER(customer_state) AS uf,
        CASE
            WHEN UPPER(customer_state) IN ('GO', 'DF', 'MS', 'MT')                    THEN 'CO'
            WHEN UPPER(customer_state) IN ('RJ', 'SP', 'MG', 'ES')                    THEN 'SE'
            WHEN UPPER(customer_state) IN ('RS', 'SC', 'PR')                          THEN 'S'
            WHEN UPPER(customer_state) IN ('AC', 'AM', 'PA', 'AP', 'RO', 'RR', 'TO')  THEN 'N'
            WHEN UPPER(customer_state) IN ('AL', 'SE', 'BA', 'PE', 'PB', 'PI', 'RN', 'CE', 'MA') THEN 'NE'
        END AS regiao  -- sem ELSE: UF desconhecida fica NULL e aparece na conferência
    FROM raw.raw_customers
)
SELECT
    o.order_id,
    o.order_status,
    o.order_purchase_timestamp::timestamp               AS data_compra,
    pp.valor_pago::float8                               AS valor_pago,
    pp.forma_principal,
    pp.parcelas,
    c.uf,
    c.regiao,
    (EXTRACT(EPOCH FROM (o.order_approved_at::timestamp
                       - o.order_purchase_timestamp::timestamp)) / 3600.0)::float8
                                                        AS horas_aprovacao
FROM raw.raw_orders AS o
JOIN pagamentos_pedido   AS pp ON pp.order_id = o.order_id     -- só pedidos com pagamento
LEFT JOIN cliente_regiao AS c  ON c.customer_id = o.customer_id
WHERE o.order_purchase_timestamp::timestamp >= '2017-01-01'
  AND o.order_purchase_timestamp::timestamp <  '2018-09-01'
  AND o.order_status NOT IN ('canceled', 'unavailable')
  AND pp.forma_principal <> 'not_defined';
*/

-- Nova versão com o Staging
SELECT
    p.id_pedido AS order_id,
    p.st_pedido AS order_status,
    p.dt_pedido AS data_compra,
    pp.vl_pagamento_total::float8 AS valor_pago,
    pp.ds_tipo_pagamento_principal AS forma_principal,
    pp.qt_parcelas AS parcelas,
    c.sg_uf_cliente AS uf,
    c.ds_regiao_cliente AS regiao,
    (EXTRACT(EPOCH FROM (p.dt_aprovacao -
                        p.dt_pedido)) / 3600.0)::float8
                            AS horas_aprovacao
FROM stg.pedidos AS p
JOIN stg.pagamentos_pedido AS pp 
    ON pp.id_pedido = p.id_pedido
LEFT JOIN stg.clientes AS c  
    ON c.id_cliente = p.id_cliente
WHERE p.ds_grupo_pedido <> 'cancelado/indisponível'
	AND pp.ds_tipo_pagamento_principal <> 'not_defined';