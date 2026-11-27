-- ==========================================================
-- 01_perfil.sql – Perfil dos dados (etapa 1)
-- Só leitura: os casts aqui não alteram a raw.
-- Os achados ("Achado:") são preenchidos por você depois de rodar;
-- as decisões vão para docs/perfil.md.
-- ==========================================================


-- ==========================================================
-- BLOCO 1 – VOLUME E PERÍODO
-- ==========================================================

-- 1.1 Primeira e última data de compra
SELECT
    MIN(order_purchase_timestamp::timestamp) AS primeira_compra,
    MAX(order_purchase_timestamp::timestamp) AS ultima_compra
FROM raw.raw_orders;

-- Achado: primeira compra em 2016-09-04 21:15:19, última em 2018-10-17 17:30:18.


-- 1.2 Pedidos por mês, incluindo meses sem nenhum pedido
--     (generate_series cria todos os meses do período; o LEFT JOIN
--     mantém os que não têm pedido, com contagem 0).
--     pct_da_mediana ajuda a escrever o critério de corte.
--     entregues mostra se os pedidos dos últimos meses já tiveram
--     tempo de chegar ao cliente.
WITH pedidos AS (
    SELECT
        DATE_TRUNC('month', order_purchase_timestamp::timestamp)::date AS mes,
        order_status
    FROM raw.raw_orders
),
limites AS (
    SELECT MIN(mes) AS mes_ini, MAX(mes) AS mes_fim
    FROM pedidos
),
meses AS (
    SELECT g.mes::date AS mes
    FROM limites,
         GENERATE_SERIES(limites.mes_ini, limites.mes_fim, INTERVAL '1 month') AS g(mes)
),
pedidos_mes AS (
    SELECT
        mes,
        COUNT(*)                                          AS pedidos,
        COUNT(*) FILTER (WHERE order_status = 'delivered') AS entregues
    FROM pedidos
    GROUP BY mes
),
serie AS (
    SELECT
        m.mes,
        COALESCE(p.pedidos, 0)   AS pedidos,
        COALESCE(p.entregues, 0) AS entregues
    FROM meses m
    LEFT JOIN pedidos_mes p ON p.mes = m.mes
),
mediana AS (
    SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pedidos) AS mediana_mensal
    FROM serie
)
SELECT
    s.mes,
    s.pedidos,
    s.entregues,
    ROUND(s.entregues * 100.0 / NULLIF(s.pedidos, 0), 1)            AS pct_entregues,
    ROUND((s.pedidos * 100.0 / md.mediana_mensal)::numeric, 1)      AS pct_da_mediana
FROM serie s
CROSS JOIN mediana md
ORDER BY s.mes;

-- Achado: meses com pct_da_mediana abaixo de 15% : 2016-09, 2016-10, 2016-11, 2016-12, 2018-09 e 2018-10 (pedidos: 1149).
--         Algum mês com 0 pedidos? Sim, 2016-11.
--         Critério de corte: 15%
--         Corte só nos gráficos de tendência ou na staging? Nos dois.
--         Últimos meses: queda real ou fim do arquivo? % entregues: Fim do arquivo.


-- 1.3 Distribuição de order_status
SELECT
    order_status,
    COUNT(*) AS pedidos,
    ROUND(COUNT(*) * 100.0 / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM raw.raw_orders
GROUP BY order_status
ORDER BY pedidos DESC;

-- Achado: (números de cada status e se bateram com a referência)
--         Grupos de status (finalizado / em andamento / cancelado ou
--         indisponível) e o que cada grupo significa para aprovação e SLA: 0.50%


-- 1.4 Distribuição de payment_type (linhas de pagamento)
SELECT
    payment_type,
    COUNT(*) AS linhas,
    ROUND(COUNT(*) * 100.0 / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM raw.raw_order_payments
GROUP BY payment_type
ORDER BY linhas DESC;

-- Achado: Temos 3 registros como "not_defined".
-- Também percebemos que existem 4 métodos de pagamento


-- 1.5 As linhas not_defined: valor e status do pedido antes de decidir
SELECT
    p.order_id,
    p.payment_sequential,
    p.payment_installments,
    p.payment_value::numeric AS valor,
    o.order_status
FROM raw.raw_order_payments p
LEFT JOIN raw.raw_orders o ON o.order_id = p.order_id
WHERE p.payment_type = 'not_defined';

-- Achado e decisão: Serão apagados.


-- ==========================================================
-- BLOCO 2 – O GRÃO DE ORDER_PAYMENTS
-- ==========================================================

-- 2.1 Linhas x pedidos distintos
SELECT
    COUNT(*)                            AS linhas,
    COUNT(DISTINCT order_id)            AS pedidos,
    COUNT(*) - COUNT(DISTINCT order_id) AS linhas_a_mais
FROM raw.raw_order_payments;

-- Achado: qual das duas contagens responde "quantos pedidos"? Pedidos (99440)
--         O que linhas_a_mais mede (e o que NÃO mede)? Mede a quantidade de parcelas pagas em todos os pedidos.


-- 2.2 Chave do grão: o par (order_id, payment_sequential) é único?
WITH repetidos AS (
    SELECT order_id, payment_sequential, COUNT(*) AS vezes
    FROM raw.raw_order_payments
    GROUP BY order_id, payment_sequential
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*)                        AS pares_repetidos,
    COALESCE(SUM(vezes), 0)         AS linhas_envolvidas
FROM repetidos;

-- Achado: Não temos linhas duplicadas
--         Grão da linha de pagamento, numa frase: "uma linha por Parcela".


-- 2.3 Quantos pagamentos cada pedido tem (window function)
--     Cada linha recebe o nº de pagamentos do pedido dela;
--     depois conta-se pedidos (DISTINCT order_id) por esse número.
WITH marcado AS (
    SELECT
        order_id,
        COUNT(*) OVER (PARTITION BY order_id) AS n_pagamentos_pedido
    FROM raw.raw_order_payments
)
SELECT
    n_pagamentos_pedido,
    COUNT(DISTINCT order_id) AS pedidos
FROM marcado
GROUP BY n_pagamentos_pedido
ORDER BY n_pagamentos_pedido;

-- Resumo: pedidos com 1 pagamento x com mais de 1
WITH marcado AS (
    SELECT
        order_id,
        COUNT(*) OVER (PARTITION BY order_id) AS n_pagamentos_pedido
    FROM raw.raw_order_payments
)
SELECT
    CASE WHEN n_pagamentos_pedido = 1 THEN '1 pagamento' ELSE 'mais de 1' END AS faixa,
    COUNT(DISTINCT order_id) AS pedidos
FROM marcado
GROUP BY 1
ORDER BY 1;

-- Achado: 96479 pedidos com 1 pagamento; 2961 com mais de 1.


-- 2.4 Pedidos com mais pagamentos: quais formas aparecem neles?
WITH por_pedido AS (
    SELECT
        order_id,
        COUNT(*)                                                    AS n_pagamentos,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas,
        SUM(payment_value::numeric)                                 AS valor_total
    FROM raw.raw_order_payments
    GROUP BY order_id
)
SELECT order_id, n_pagamentos, formas, valor_total
FROM por_pedido
ORDER BY n_pagamentos DESC, order_id
LIMIT 10;

-- Achado: os pedidos com muitos pagamentos são de que forma? Voucher ou Credit Card


-- 2.5 payment_sequential x posição real dentro do pedido
--     posicao = ROW_NUMBER() na ordem do payment_sequential (inteiro).
--     order_id no ORDER BY só desempata se houver sequential repetido (ver 2.2).
WITH seq AS (
    SELECT
        order_id,
        payment_sequential::int AS payment_sequential,
        ROW_NUMBER() OVER (
            PARTITION BY order_id
            ORDER BY payment_sequential::int, payment_type, payment_value::numeric
        ) AS posicao
    FROM raw.raw_order_payments
),
divergentes AS (
    SELECT order_id, payment_sequential, posicao
    FROM seq
    WHERE payment_sequential <> posicao
)
SELECT
    COUNT(*)                 AS linhas_divergentes,
    COUNT(DISTINCT order_id) AS pedidos_divergentes
FROM divergentes;

-- Padrão dos pedidos divergentes: começa acima de 1, tem buraco ou repete?
WITH resumo AS (
    SELECT
        order_id,
        MIN(payment_sequential::int)            AS seq_min,
        MAX(payment_sequential::int)            AS seq_max,
        COUNT(*)                                AS linhas,
        COUNT(DISTINCT payment_sequential::int) AS seq_distintos
    FROM raw.raw_order_payments
    GROUP BY order_id
),
classificado AS (
    SELECT
        order_id,
        CASE
            WHEN seq_distintos < linhas THEN 'sequential repetido'
            WHEN seq_min > 1            THEN 'começa acima de 1'
            WHEN seq_max > linhas       THEN 'buraco na sequência'
            ELSE 'ok'
        END AS padrao
    FROM resumo
)
SELECT padrao, COUNT(*) AS pedidos
FROM classificado
GROUP BY padrao
ORDER BY pedidos DESC;

-- Achado: 80 linhas em 99440 pedidos; padrão: começa acima de 1
--         Isso afeta alguma métrica (soma do valor por pedido, contagem de pedidos)? Sim, no cálculo de parcelas.


-- 2.6 Combinações de forma de pagamento no mesmo pedido
WITH combo AS (
    SELECT
        order_id,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas
    FROM raw.raw_order_payments
    GROUP BY order_id
)
SELECT
    formas,
    COUNT(*) AS pedidos,
    ROUND(COUNT(*) * 100.0 / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM combo
GROUP BY formas
ORDER BY pedidos DESC;

-- Achado: Temos alguns pedidos como "not defined" e um com credit_card + debit_card


-- 2.7 Valor zero e parcelas zero (com cast: '0' em texto não acha '0.0')
SELECT
    p.order_id,
    p.payment_sequential,
    p.payment_type,
    p.payment_installments::int AS parcelas,
    p.payment_value::numeric    AS valor,
    o.order_status
FROM raw.raw_order_payments p
LEFT JOIN raw.raw_orders o ON o.order_id = p.order_id
WHERE p.payment_value::numeric = 0
   OR p.payment_installments::int = 0
ORDER BY p.payment_type, p.order_id;

-- Resumo por forma de pagamento
SELECT
    payment_type,
    COUNT(*) FILTER (WHERE payment_value::numeric = 0)    AS valor_zero,
    COUNT(*) FILTER (WHERE payment_installments::int = 0) AS parcelas_zero
FROM raw.raw_order_payments
WHERE payment_value::numeric = 0
   OR payment_installments::int = 0
GROUP BY payment_type
ORDER BY payment_type;

-- Achado: 9 linhas com valor zero; 2 com parcelas zero; formas: credit card, not defined e voucher
--         Decisão para a staging (corrigir, marcar ou apagar, com o efeito
--         na soma paga do pedido): Apagar, pois não afeta na quantidade total.