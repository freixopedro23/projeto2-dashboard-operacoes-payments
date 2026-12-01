-- ==========================================================
-- 01_perfil.sql – Perfil dos dados (etapa 1)
-- Só leitura: os casts aqui não alteram a raw.
-- ==========================================================


-- ==========================================================
-- BLOCO 1 – VOLUME E PERÍODO
-- ==========================================================

-- 1.1 Primeira e última data de compra
SELECT
    MIN(order_purchase_timestamp::timestamp) AS primeira_compra,
    MAX(order_purchase_timestamp::timestamp) AS ultima_compra
FROM raw.raw_orders;

-- Achado: primeira compra em 04/09/2016 21:15:19; última em 17/10/2018 17:30:18.


-- 1.2 Pedidos por mês, incluindo meses sem nenhum pedido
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
    ROUND(s.entregues * 100.0 / NULLIF(s.pedidos, 0), 1)       AS pct_entregues,
    ROUND((s.pedidos * 100.0 / md.mediana_mensal)::numeric, 1) AS pct_da_mediana
FROM serie s
CROSS JOIN mediana md
ORDER BY s.mes;

-- 1.2b Total exato dos meses abaixo do critério (15% da mediana mensal)
WITH pedidos_mes AS (
    SELECT
        DATE_TRUNC('month', order_purchase_timestamp::timestamp)::date AS mes,
        COUNT(*) AS pedidos
    FROM raw.raw_orders
    GROUP BY 1
),
mediana AS (
    SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pedidos) AS mediana_mensal
    FROM pedidos_mes
)
SELECT
    STRING_AGG(TO_CHAR(p.mes, 'YYYY-MM'), ', ' ORDER BY p.mes) AS meses_cortados,
    SUM(p.pedidos)                                             AS pedidos_cortados
FROM pedidos_mes p
CROSS JOIN mediana md
WHERE p.pedidos < 0.15 * md.mediana_mensal;
-- Obs.: aqui a mediana é calculada só com os meses que têm pedido (sem o
-- 2016-11 zerado), então pode diferir um pouco da 1.2. Com estes volumes,
-- os meses cortados são os mesmos.

-- Achado:
--   Meses abaixo de 15% da mediana mensal: 2016-09 (4), 2016-10 (324),
--   2016-11 (0), 2016-12 (1), 2018-09 (16) e 2018-10 (4).
--   Total: 349 pedidos.
--   2016-11 não tem nenhum pedido: só aparece por causa do generate_series.
--   Últimos meses: % entregues em 2018-09 = 25% (4 de 16) e em 2018-10 = 0% (0 de 4)
--   Fim do arquivo, e não queda real: a última compra é de 17/10/2018 e os
--   pedidos de setembro e outubro quase não tiveram tempo de ser entregues.
-- Decisão:
--   Período de análise: 01/2017 a 08/2018 (20 meses completos).
--   Corte nos gráficos e na staging. A staging fica com 99.092 pedidos
--   (99.441 − 349); a conferência da etapa 6 compara com a
--   staging filtrada, não com a raw.
--   Atenção para a etapa 3: os pedidos de 2018-07 e 2018-08 também tiveram
--   menos tempo para chegar. Medir o SLA só com os entregues deixa os meses
--   recentes mais rápidos do que são (só os pedidos rápidos já chegaram).


-- 1.3 Distribuição de order_status
SELECT
    order_status,
    COUNT(*) AS pedidos,
    ROUND(COUNT(*) * 100.0 / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM raw.raw_orders
GROUP BY order_status
ORDER BY pedidos DESC;

-- Achado:
--   delivered 96.478 · shipped 1.107 · canceled 625 · unavailable 609 ·
--   invoiced 314 · processing 301 · created 5 · approved 2.
-- Grupos:
--   Finalizado ............ delivered
--   Em andamento .......... created, approved, invoiced, processing, shipped
--   Cancelado/indisponível  canceled, unavailable
-- O que cada grupo significa:
--   SLA de entrega: só os finalizados têm o ciclo completo. Os em andamento
--   ainda não terminaram: entram na contagem de pedidos, mas não na média de
--   tempo até a entrega.
--   Aprovação: depende do bloco 7 (definição de pedido aprovado). Cancelado
--   não é o mesmo que recusado: um pedido pode ser aprovado e cancelado depois.


-- 1.4 Distribuição de payment_type (linhas de pagamento)
SELECT
    payment_type,
    COUNT(*) AS linhas,
    ROUND(COUNT(*) * 100.0 / NULLIF(SUM(COUNT(*)) OVER (), 0), 2) AS pct
FROM raw.raw_order_payments
GROUP BY payment_type
ORDER BY linhas DESC;

-- Achado:
--   credit_card 76.795 (73,92%) · boleto 19.784 (19,04%) · voucher 5.775 (5,56%) ·
--   debit_card 1.529 (1,47%) · not_defined 3 (0,00%).
--   4 formas de pagamento reais + not_defined.
--   A contagem é de LINHAS de pagamento, não de pedidos: o voucher aparece
--   inflado porque um pedido pode ter vários vouchers (ver 2.4).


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

-- 1.5b Os pedidos not_defined têm algum outro pagamento?
SELECT
    p.order_id,
    COUNT(*)                                             AS linhas_no_pedido,
    COUNT(*) FILTER (WHERE p.payment_type <> 'not_defined') AS outros_pagamentos
FROM raw.raw_order_payments p
WHERE p.order_id IN (
    SELECT order_id FROM raw.raw_order_payments WHERE payment_type = 'not_defined'
)
GROUP BY p.order_id;

-- Achado: 3 linhas, valor 0,00, status dos pedidos 'canceled';
--         outros pagamentos nesses pedidos: 0.
-- Decisão:
--   Se for o único pagamento do pedido, apagar a linha cria 3 pedidos sem
--   pagamento (o bloco 4 passa a acusar órfãos criados por nós).
--   Manter a linha e mapear a forma para "não informado" (chave −2 na
--   dimensão de forma de pagamento, etapa 4). Valor zero: não muda TPV.


-- ==========================================================
-- BLOCO 2 – O GRÃO DE ORDER_PAYMENTS
-- ==========================================================

-- 2.1 Linhas x pedidos distintos
SELECT
    COUNT(*)                            AS linhas,
    COUNT(DISTINCT order_id)            AS pedidos,
    COUNT(*) - COUNT(DISTINCT order_id) AS linhas_a_mais
FROM raw.raw_order_payments;

-- 2.1b Parcela não é linha: um cartão em 10x ou mais vira quantas linhas?
WITH cartao_parcelado AS (
    SELECT DISTINCT order_id
    FROM raw.raw_order_payments
    WHERE payment_type = 'credit_card'
      AND payment_installments::int >= 10
)
SELECT
    p.order_id,
    COUNT(*)                                  AS linhas_no_pedido,
    STRING_AGG(p.payment_type || ' ' || p.payment_installments || 'x', ' + '
               ORDER BY p.payment_sequential::int) AS pagamentos
FROM raw.raw_order_payments p
JOIN cartao_parcelado c ON c.order_id = p.order_id
GROUP BY p.order_id
ORDER BY linhas_no_pedido, p.order_id
LIMIT 10;

-- Achado:
--   "Quantos pedidos" = COUNT(DISTINCT order_id) = 99.440. COUNT(*) = 103.886
--   conta linhas de pagamento.
--   linhas_a_mais = 4.446 = pagamentos ADICIONAIS além do primeiro de cada
--   pedido (um segundo cartão, cada voucher a mais).
--   NÃO é o número de parcelas: as parcelas estão na coluna
--   payment_installments, e um cartão em 10x é uma linha só (2.1b).
--   NÃO é o número de pedidos com mais de um pagamento (2.961, ver 2.3):
--   um pedido com 29 pagamentos soma 28 a linhas_a_mais e só 1 aos 2.961.


-- 2.2 Chave do grão: o par (order_id, payment_sequential) é único?
WITH repetidos AS (
    SELECT order_id, payment_sequential, COUNT(*) AS vezes
    FROM raw.raw_order_payments
    GROUP BY order_id, payment_sequential
    HAVING COUNT(*) > 1
)
SELECT
    COUNT(*)                AS pares_repetidos,
    COALESCE(SUM(vezes), 0) AS linhas_envolvidas
FROM repetidos;

-- Achado: 0 pares repetidos. (order_id, payment_sequential) é a chave da tabela.
-- Grão: "uma linha por meio de pagamento usado no pedido". Um pedido pago
--   com cartão em 3x e um voucher tem 2 linhas; o 3x fica na coluna
--   payment_installments.


-- 2.3 Quantos pagamentos cada pedido tem (window function)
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

-- Achado: 96.479 pedidos com 1 pagamento (97,0%); 2.961 com mais de 1 (3,0%).
--   96.479 + 2.961 = 99.440 (fecha com a 2.1).


-- 2.4 Pedidos com mais pagamentos: quais formas aparecem neles?
WITH por_pedido AS (
    SELECT
        order_id,
        COUNT(*)                                                       AS n_pagamentos,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas,
        SUM(payment_value::numeric)                                    AS valor_total
    FROM raw.raw_order_payments
    GROUP BY order_id
)
SELECT order_id, n_pagamentos, formas, valor_total
FROM por_pedido
ORDER BY n_pagamentos DESC, order_id
LIMIT 10;

-- 2.4b Pedidos com 3 ou mais pagamentos, por combinação de formas
WITH por_pedido AS (
    SELECT
        order_id,
        COUNT(*)                                                       AS n_pagamentos,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas
    FROM raw.raw_order_payments
    GROUP BY order_id
)
SELECT formas, COUNT(*) AS pedidos, MAX(n_pagamentos) AS max_pagamentos
FROM por_pedido
WHERE n_pagamentos >= 3
GROUP BY formas
ORDER BY pedidos DESC;

-- Achado: os pedidos do topo (29, 26 e 22 pagamentos) são só de voucher ou
--   credit_card + voucher. Pedidos com 3+ pagamentos: 579, sendo 376 (65%)
--   credit_card + voucher e 203 (35%) só voucher. O cartão aparece como complemento do voucher,
--   não como vários cartões.
--   Consequência: contar LINHAS por forma de pagamento infla o voucher.
--   No dashboard, "forma de pagamento" por pedido precisa de uma regra
--   (ex.: a forma de maior valor no pedido) ou de um rótulo de combinação.


-- 2.5 payment_sequential x posição real dentro do pedido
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

-- Padrão dos pedidos divergentes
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

-- 2.5b Os pedidos que começam acima de 1: forma, valor pago e itens
--   (ponte para o bloco 5: se o pagamento 1 sumiu, o pedido aparece como
--   "pago a menos" na conciliação)
WITH resumo AS (
    SELECT
        order_id,
        MIN(payment_sequential::int)                                   AS seq_min,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas,
        SUM(payment_value::numeric)                                    AS pago
    FROM raw.raw_order_payments
    GROUP BY order_id
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
)
SELECT
    r.order_id,
    r.seq_min,
    r.formas,
    r.pago,
    i.valor_itens,
    r.pago - i.valor_itens AS diferenca
FROM resumo r
LEFT JOIN itens i ON i.order_id = r.order_id
WHERE r.seq_min > 1
ORDER BY diferenca;

-- Achado: 82 linhas divergentes em 80 pedidos. Padrão: 80 pedidos começam acima de 1,
--   0 têm buraco, 0 repetem.
-- Efeito:
--   Soma do valor por pedido: não muda. Contagem de pedidos: não muda.
--   Parcelas: não têm relação com o payment_sequential.
--   Muda se alguém usar "payment_sequential = 1" para achar o pagamento
--   principal: esses pedidos ficariam sem forma principal.
--   Conciliação desses 80 pedidos (5.4): 79 batem e 1 está sem item;
--   nenhum pago a menos. Os 2 com diferença de −R$ 0,01 na 2.5b estão
--   dentro da tolerância de R$ 0,01: contam como "bate".
--   Conclusão: o dinheiro está todo lá. O sequential começando acima de 1
--   é só numeração (a hipótese de "pagamento 1 ausente" não se sustenta).
-- Decisão: não corrigir o sequential. Nunca usar sequential = 1 como regra;
--   a forma principal sai da regra definida na 2.4.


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

-- Achado: 97,74 % dos pedidos usam uma forma só (somando credit_card, boleto,
--   voucher e debit_card sozinhos). Combinação mais comum: credit_card + voucher (2245 pedidos,
--   2,26 %) [referência: credit_card + voucher]. Raras: credit_card +
--   debit_card (1 pedido) e not_defined (3 pedidos).
--   Boleto não aparece combinado com cartão? Não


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

-- 2.7b Quanto dinheiro está nas linhas de parcela zero?
SELECT
    COUNT(*)                    AS linhas,
    SUM(payment_value::numeric) AS valor_nessas_linhas
FROM raw.raw_order_payments
WHERE payment_installments::int = 0;

-- Achado: 9 linhas com valor zero (voucher 6 e not_defined 3
--   [referência: 6 e 3], conferido); 2 linhas com parcela zero, ambas
--   credit_card, com R$ 188,63 no total (2.7b).
-- Decisão:
--   Valor zero: manter. Não muda o TPV; apagar mudaria a contagem de linhas
--   e as combinações (e, no not_defined, criaria pedidos sem pagamento).
--   Marcar com uma flag valor_zero na staging.
--   Parcela zero: NÃO apagar. São linhas de cartão com valor maior que zero;
--   apagar tira R$ 188,63 do pago desses pedidos e a conciliação do bloco 5
--   acusaria "pago a menos" criado por nós. Corrigir para 1 (à vista) na
--   staging, com uma flag parcelas_corrigida, e registrar no perfil.md.


-- ==========================================================
-- BLOCO 3 – CLIENTES
-- ==========================================================

-- 3.1 customer_id em orders: linhas x distintos
SELECT
    COUNT(*)                               AS linhas,
    COUNT(DISTINCT customer_id)            AS customer_ids,
    COUNT(*) - COUNT(DISTINCT customer_id) AS linhas_a_mais
FROM raw.raw_orders;

-- Achado: 99.441 linhas e 99.441 customer_id distintos (linhas_a_mais = 0).
--   Cada customer_id aparece em um pedido só: ele é o "cliente daquele
--   pedido", não a pessoa. Quem identifica a pessoa é o customer_unique_id.


-- 3.2 Quantas pessoas diferentes existem?
SELECT
    COUNT(*)                                      AS linhas,
    COUNT(DISTINCT customer_unique_id)            AS pessoas,
    COUNT(*) - COUNT(DISTINCT customer_unique_id) AS linhas_a_mais
FROM raw.raw_customers;

-- Achado: 96.096 pessoas (customer_unique_id distintos) em 99.441 linhas.
--   linhas_a_mais = 3.345 = linhas além da primeira de cada pessoa, ou seja,
--   pedidos de recompra. NÃO é o número de pessoas nem o de clientes que
--   recompraram (2.997, ver 3.3): quem fez 5 pedidos soma 4 aqui e 1 lá.
-- Decisão: a dimensão cliente usa customer_unique_id como chave de negócio.


-- 3.3 Quantas pessoas compraram duas vezes ou mais?
--     Contar linhas de customers por pessoa conta pedidos, porque a 3.1
--     mostrou que cada customer_id corresponde a exatamente um pedido.
WITH marcado AS (
    SELECT
        customer_unique_id,
        COUNT(*) OVER (PARTITION BY customer_unique_id) AS n_pedidos_cliente
    FROM raw.raw_customers
)
SELECT
    CASE WHEN n_pedidos_cliente = 1 THEN '1 pedido' ELSE '2 ou mais' END AS faixa,
    COUNT(DISTINCT customer_unique_id) AS pessoas,
    ROUND(COUNT(DISTINCT customer_unique_id) * 100.0
          / SUM(COUNT(DISTINCT customer_unique_id)) OVER (), 2)       AS pct,
    MAX(n_pedidos_cliente)                                            AS max_pedidos
FROM marcado
GROUP BY 1
ORDER BY 1;

-- Achado: 93.099 pessoas com 1 pedido (96,88 %) e 2.997 com 2 ou mais (3,12 %);
--   93.099 + 2.997 = 96.096 (fecha com a 3.2). Máximo de pedidos de uma
--   pessoa: 17.
--   Recompra é rara: "clientes recorrentes" não sustenta uma página do
--   dashboard; no máximo um indicador.


-- 3.4 Pessoas com mais de uma cidade ou UF entre pedidos
WITH por_pessoa AS (
    SELECT
        customer_unique_id,
        COUNT(*)                       AS n_pedidos,
        COUNT(DISTINCT customer_state) AS n_ufs,
        COUNT(DISTINCT customer_city)  AS n_cidades
    FROM raw.raw_customers
    GROUP BY customer_unique_id
)
SELECT
    COUNT(*) FILTER (WHERE n_pedidos >= 2) AS recorrentes,
    COUNT(*) FILTER (WHERE n_ufs >= 2)     AS mais_de_uma_uf,
    COUNT(*) FILTER (WHERE n_cidades >= 2) AS mais_de_uma_cidade
FROM por_pessoa;

-- Achado: 39 pessoas com pedidos em UFs diferentes e 122 em cidades
--   diferentes, entre 2.997 recorrentes (39 = 0,04 % das 96.096 pessoas).
-- Decisão: SCD 1 não serve, porque reescreveria a região de
--   pedidos antigos. Mas, como a região está no customers de CADA pedido
--   (customer_id), a região da época já vem por pedido. Duas saídas:
--   (a) dimensão cliente com SCD 2 por customer_unique_id; ou
--   (b) região como atributo do pedido (dimensão geográfica ligada à fato
--       pelo customer_id do pedido), e a dimensão cliente sem endereço.
--   Escolha na etapa 4. Com 39 casos, o impacto no TPV por região é mínimo.


-- ==========================================================
-- BLOCO 4 – INTEGRIDADE
-- ==========================================================

-- 4.0 order_id é único em orders?
SELECT
    COUNT(*)                 AS linhas,
    COUNT(DISTINCT order_id) AS order_ids
FROM raw.raw_orders;

-- Achado: 99.441 linhas e 99.441 order_id distintos: order_id é a chave de
--   orders, e DISTINCT order_id em consultas só de orders sobra.


-- 4.1 Pedidos sem pagamento (com status)
SELECT
    o.order_id,
    o.order_status,
    o.order_purchase_timestamp
FROM raw.raw_orders AS o
WHERE NOT EXISTS (
    SELECT 1 FROM raw.raw_order_payments AS p WHERE p.order_id = o.order_id
);

-- Achado: 1 pedido sem pagamento: order_id bfbd0f9bdef84302105ad712db648a6c (status delivered, comprado
--   em 15/09/2016 12:16:38). Delivered sem pagamento é anomalia.
-- Decisão: o pedido é de setembro de 2016, período cortado no bloco 1.
--   Depois do corte, a staging fica com 0 pedidos sem pagamento.
--   Registrar a anomalia no perfil.md.


-- 4.2 Pagamentos sem pedido
SELECT p.order_id
FROM raw.raw_order_payments AS p
WHERE NOT EXISTS (
    SELECT 1 FROM raw.raw_orders AS o WHERE o.order_id = p.order_id
);

-- Achado: 0 pagamentos sem pedido.


-- 4.3a Pedidos sem item
SELECT COUNT(*) AS pedidos_sem_item
FROM raw.raw_orders AS o
WHERE NOT EXISTS (
    SELECT 1 FROM raw.raw_order_items AS i WHERE i.order_id = o.order_id
);

-- Achado: 775 pedidos sem item.


-- 4.3b Pedidos sem item por status, e se têm pagamento
WITH sem_item AS (
    SELECT o.order_id, o.order_status
    FROM raw.raw_orders AS o
    WHERE NOT EXISTS (
        SELECT 1 FROM raw.raw_order_items AS i WHERE i.order_id = o.order_id
    )
),
pago AS (
    SELECT order_id, SUM(payment_value::numeric) AS valor_pago
    FROM raw.raw_order_payments
    GROUP BY order_id
)
SELECT
    s.order_status,
    COUNT(*)                                            AS pedidos,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2)  AS pct,
    COUNT(p.order_id)                                   AS com_pagamento,
    COALESCE(SUM(p.valor_pago), 0)                      AS valor_pago
FROM sem_item s
LEFT JOIN pago p ON p.order_id = s.order_id
GROUP BY s.order_status
ORDER BY pedidos DESC;

-- Achado: 77,81% dos pedidos sem item são unavailable (produto
--   indisponível: faz sentido não ter item; 603 pedidos, R$ 124.339,02).
--   O resto: canceled 164 (21,16%; R$ 37.337,87), created 5, invoiced 2 e
--   1 shipped. Shipped sem item é anomalia:
--   algo enviado deveria ter item.
--   100% desses pedidos têm pagamento, somando R$ 162.591,95.
-- Decisão:
--   Ficam na base. Entram na contagem de pedidos e na taxa de aprovação.
--   TPV: pedido canceled ou unavailable provavelmente teve o pagamento
--   estornado. Somar os R$ 162.591,95 infla o volume transacionado.
--   Sugestão: TPV = valor pago dos pedidos fora do grupo
--   "cancelado/indisponível" (bloco 1.3); o valor dos cancelados vira uma
--   métrica própria ("valor cancelado"). Decisão final no fim do bloco 5.
--   No bloco 5 eles caem em "sem item", não em "pago a mais".
--   Não entram em métricas por vendedor (sem item, não há vendedor):
--   vendedor −3 "não encontrado" na fato de pedido.
--   O shipped sem item fica listado no perfil.md como anomalia.


-- 4.4 Itens com seller_id que não existe em sellers
SELECT COUNT(*) AS itens_sem_vendedor
FROM raw.raw_order_items AS i
WHERE NOT EXISTS (
    SELECT 1 FROM raw.raw_sellers AS s WHERE s.seller_id = i.seller_id
);

-- Achado: 0 itens com vendedor inexistente.


-- 4.5 Pedidos com customer_id que não existe em customers
SELECT COUNT(*) AS pedidos_sem_cliente
FROM raw.raw_orders AS o
WHERE NOT EXISTS (
    SELECT 1 FROM raw.raw_customers AS c WHERE c.customer_id = o.customer_id
);

-- Achado: 0 pedidos com cliente inexistente.


-- ==========================================================
-- BLOCO 5 – CONCILIAÇÃO PEDIDO x ITENS
-- Cada lado é agregado por pedido ANTES do join: juntar pagamentos e
-- itens linha a linha multiplicaria as somas (2 pagamentos x 3 itens = 6).
-- ==========================================================

-- 5.1 Classificação de cada pedido e resumo por classe
WITH pago AS (
    SELECT order_id, SUM(payment_value::numeric) AS valor_pago
    FROM raw.raw_order_payments
    GROUP BY order_id
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
),
conciliado AS (
    SELECT
        COALESCE(p.order_id, i.order_id) AS order_id,
        p.valor_pago,
        i.valor_itens,
        p.valor_pago - i.valor_itens     AS diferenca,
        CASE
            WHEN p.order_id IS NULL                            THEN 'sem pagamento'
            WHEN i.order_id IS NULL                            THEN 'sem item'
            WHEN ABS(p.valor_pago - i.valor_itens) <= 0.01     THEN 'bate'
            WHEN p.valor_pago > i.valor_itens                  THEN 'pago a mais'
            ELSE                                                    'pago a menos'
        END AS classe
    FROM pago p
    FULL OUTER JOIN itens i ON i.order_id = p.order_id
)
SELECT
    classe,
    COUNT(*)                                           AS pedidos,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pct,
    ROUND(SUM(diferenca), 2)                           AS soma_diferenca,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY diferenca)::numeric, 2) AS mediana_diferenca
FROM conciliado
GROUP BY classe
ORDER BY pedidos DESC;
-- Conferências: a soma de "pedidos" = 99.441 menos os pedidos que não têm
-- nem pagamento nem item (eles não aparecem em nenhum dos lados).
-- "sem item" tem que bater com a coluna com_pagamento da 4.3b, e
-- "sem pagamento" com os pedidos da 4.1 que têm item.

-- Achado: bate 98.362 pedidos (98,91%); sem item 775 (0,78%, fecha com a 4.3a);
--   pago a mais 264 (0,27%), soma da diferença R$ 3.070,14; pago a menos 39
--   (0,04%), soma R$ 199,08; sem pagamento 1 (o pedido da 4.1, que tem item).
--   98.362 + 775 + 264 + 39 + 1 = 99.441 (fecha com o total de pedidos).
--   Percentuais de PEDIDOS, não de itens.


-- 5.2 Onde se concentra a diferença: forma principal e parcelas
--     Forma principal = forma de MAIOR valor no pedido (regra da 2.4),
--     escolhida com ROW_NUMBER(); desempate pelo payment_sequential.
--     Parcelas = maior payment_installments do pedido.
WITH ranqueado AS (
    SELECT
        order_id,
        payment_type,
        payment_installments::int AS parcelas,
        ROW_NUMBER() OVER (
            PARTITION BY order_id
            ORDER BY payment_value::numeric DESC, payment_sequential::int
        ) AS rn
    FROM raw.raw_order_payments
),
por_pedido AS (
    SELECT
        order_id,
        MAX(payment_type) FILTER (WHERE rn = 1) AS forma_principal,
        MAX(parcelas)                           AS parcelas
    FROM ranqueado
    GROUP BY order_id
),
pago AS (
    SELECT order_id, SUM(payment_value::numeric) AS valor_pago
    FROM raw.raw_order_payments
    GROUP BY order_id
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
),
conciliado AS (
    SELECT
        pp.forma_principal,
        CASE
            WHEN pp.parcelas <= 1 THEN '1x'
            WHEN pp.parcelas <= 3 THEN '2-3x'
            WHEN pp.parcelas <= 6 THEN '4-6x'
            ELSE                       '7x ou mais'
        END AS faixa_parcelas,
        CASE
            WHEN ABS(p.valor_pago - i.valor_itens) <= 0.01 THEN 'bate'
            WHEN p.valor_pago > i.valor_itens              THEN 'pago a mais'
            ELSE                                                'pago a menos'
        END AS classe
    FROM pago p
    JOIN itens i       ON i.order_id  = p.order_id
    JOIN por_pedido pp ON pp.order_id = p.order_id
)
SELECT
    forma_principal,
    faixa_parcelas,
    COUNT(*)                                                     AS pedidos,
    COUNT(*) FILTER (WHERE classe = 'bate')                      AS bate,
    COUNT(*) FILTER (WHERE classe = 'pago a mais')               AS pago_a_mais,
    COUNT(*) FILTER (WHERE classe = 'pago a menos')              AS pago_a_menos,
    ROUND(COUNT(*) FILTER (WHERE classe <> 'bate') * 100.0
          / COUNT(*), 2)                                         AS pct_nao_bate
FROM conciliado
GROUP BY forma_principal, faixa_parcelas
ORDER BY forma_principal, faixa_parcelas;

-- Achado: o "não bate" se concentra no cartão de crédito, quase todo como
--   pago a mais: 104 pedidos em 7x ou mais, 96 em 4-6x e 48 em 2-3x.
--   Cartão em 1x: só 3 pedidos pagos a mais, contra 248 em 2x ou mais.
--   A diferença aparece com o parcelamento (sustenta a hipótese da 5.3).
--   Voucher: 5 pedidos que não batem, no total. Boleto: 14 (8 a mais e
--   6 a menos). Débito: 7, todos pago a menos.


-- 5.3 Tamanho da diferença por número de parcelas (cartão, pagamento único)
--     Se a diferença crescer com as parcelas, ela é regra de negócio, não erro.
WITH pagamento_unico AS (
    SELECT
        order_id,
        payment_installments::int AS parcelas,
        payment_value::numeric    AS valor_pago
    FROM raw.raw_order_payments
    WHERE payment_type = 'credit_card'
      AND order_id IN (
          SELECT order_id FROM raw.raw_order_payments
          GROUP BY order_id HAVING COUNT(*) = 1
      )
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
)
SELECT
    u.parcelas,
    COUNT(*)                                                   AS pedidos,
    COUNT(*) FILTER (WHERE ABS(u.valor_pago - i.valor_itens) > 0.01) AS nao_batem,
    ROUND(COUNT(*) FILTER (WHERE ABS(u.valor_pago - i.valor_itens) > 0.01) * 100.0
          / COUNT(*), 2)                                       AS pct_nao_batem,
    ROUND(AVG((u.valor_pago - i.valor_itens) / NULLIF(i.valor_itens, 0) * 100)
          FILTER (WHERE ABS(u.valor_pago - i.valor_itens) > 0.01), 2)
                                                               AS dif_pct_entre_nao_batem
FROM pagamento_unico u
JOIN itens i ON i.order_id = u.order_id
GROUP BY u.parcelas
ORDER BY u.parcelas;

-- Achado: a média sobre TODOS os pedidos fica perto de 0% até 10x porque
--   quase todos batem (diferença zero) e diluem os poucos que não batem.
--   Por isso a consulta agora mostra pct_nao_batem (que % dos pedidos de
--   cada nº de parcelas não bate) e a diferença só entre os que não batem.
--   pct_nao_batem: 1x 0,03% · 2x 0,11% · 3x 0,34% · 4x 0,58% · 5x 0,63% ·
--   6x 0,84% · 7x 1,07% · 10x 0,82% (11x em diante: amostras pequenas,
--   de 5 a 127 pedidos, com % alta). Cresce com as parcelas: sim.
--   Diferença entre os que não batem: 2x +2,93% · 3x +5,19% · 6x +8,35% ·
--   10x +11,29% · 12x +15,50% · 20x a 24x, entre +24% e +29%. Em 1x ela é
--   negativa (−5,97%, poucos casos de pago a menos), ou seja, sem juros.
-- Conclusão (sustentada pela 5.2: 3 pagos a mais em 1x x 248 em 2x ou mais):
--   o valor pago acima de preço + frete no cartão parcelado é, muito
--   provavelmente, juro do parcelamento cobrado do comprador. É regra de
--   negócio, não erro de conciliação.


-- 5.4 Os pedidos que começam acima de 1 (2.5b) na conciliação
WITH seq AS (
    SELECT order_id
    FROM raw.raw_order_payments
    GROUP BY order_id
    HAVING MIN(payment_sequential::int) > 1
),
pago AS (
    SELECT order_id, SUM(payment_value::numeric) AS valor_pago
    FROM raw.raw_order_payments
    GROUP BY order_id
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
)
SELECT
    CASE
        WHEN i.order_id IS NULL                        THEN 'sem item'
        WHEN ABS(p.valor_pago - i.valor_itens) <= 0.01 THEN 'bate'
        WHEN p.valor_pago > i.valor_itens              THEN 'pago a mais'
        ELSE                                                'pago a menos'
    END AS classe,
    COUNT(*) AS pedidos
FROM seq s
JOIN pago p       ON p.order_id = s.order_id
LEFT JOIN itens i ON i.order_id = s.order_id
GROUP BY 1
ORDER BY pedidos DESC;

-- Achado: 79 batem e 1 aparece sem item; nenhum pago a menos.
--   A hipótese de pagamento 1 ausente cai (ver 2.5).


-- 5.5 As 10 maiores diferenças em valor absoluto, com status e formas
WITH pago AS (
    SELECT
        order_id,
        SUM(payment_value::numeric)                                    AS valor_pago,
        STRING_AGG(DISTINCT payment_type, ' + ' ORDER BY payment_type) AS formas,
        MAX(payment_installments::int)                                 AS parcelas
    FROM raw.raw_order_payments
    GROUP BY order_id
),
itens AS (
    SELECT order_id, SUM(price::numeric + freight_value::numeric) AS valor_itens
    FROM raw.raw_order_items
    GROUP BY order_id
)
SELECT
    p.order_id,
    o.order_status,
    p.formas,
    p.parcelas,
    p.valor_pago,
    i.valor_itens,
    p.valor_pago - i.valor_itens AS diferenca
FROM pago p
JOIN itens i           ON i.order_id = p.order_id
JOIN raw.raw_orders o  ON o.order_id = p.order_id
WHERE ABS(p.valor_pago - i.valor_itens) > 0.01
ORDER BY ABS(p.valor_pago - i.valor_itens) DESC
LIMIT 10;

-- Achado: as 10 maiores diferenças são de cartão de crédito em pedidos
--   delivered, de 5 a 24 parcelas (a maioria em 10x); 9 pagos a mais e
--   1 pago a menos (−R$ 51,62, em 5x). Batem com a conclusão da 5.2 e da 5.3:
--   quanto mais parcelas, maior a chance de o pago passar dos itens.

-- Decisão para o dashboard:
--   Valor do pedido no TPV: valor PAGO. Por quê: é o que passou pelo meio
--   de pagamento (inclui o juro do parcelamento, se a 5.3 confirmar) e
--   existe para os pedidos sem item. O valor dos itens fica como
--   "valor de venda", para comparar.
--   Pedidos canceled/unavailable fora do TPV (ver 4.3b).
--   Limite a citar no README: no cartão parcelado, o valor pago pode incluir
--   juros e superar preço + frete: 264 pedidos (0,27%), R$ 3.070,14 no total.


-- ==========================================================
-- BLOCO 6 – DATAS
-- ==========================================================

-- 6.1 Datas nulas por status
SELECT
    order_status,
    COUNT(*)                                                      AS pedidos,
    COUNT(*) FILTER (WHERE order_approved_at IS NULL)             AS aprovacao_nula,
    COUNT(*) FILTER (WHERE order_delivered_carrier_date IS NULL)  AS envio_nulo,
    COUNT(*) FILTER (WHERE order_delivered_customer_date IS NULL) AS entrega_nula,
    COUNT(*) FILTER (WHERE order_estimated_delivery_date IS NULL) AS estimada_nula
FROM raw.raw_orders
GROUP BY ROLLUP (order_status)
ORDER BY order_status NULLS LAST;
-- A última linha (status nulo) é o total do ROLLUP e tem que dar
-- 160 / 1.783 / 2.965 / 0.

-- Achado (copie a tabela do resultado):
--   status        pedidos  aprov_nula  envio_nulo  entrega_nula
--   approved      2	    0			2			2	
--   canceled      625		141			550			619
--   created       5		5			5			5
--   delivered     96.478   14          2           8
--   invoiced      314		0			314			314
--   processing    301		0			301			301
--   shipped       1107		0			0			1107
--   unavailable   609		0			609			609
--   total         99.441   160         1.783       2.965   (estimada: 0)
-- Decisão, por coluna e grupo de status:
--   Aprovação nula:
--     created, canceled, unavailable → −1 (não chegou a ser aprovado)
--     delivered, shipped, invoiced, processing, approved → −2 (devia ter)
--   Envio nulo:
--     created, approved, invoiced, processing, canceled, unavailable → −1
--     shipped, delivered → −2
--   Entrega nula:
--     tudo que não é delivered → −1 (não entregue ainda ou nunca)
--     delivered → −2
--   Estimada: sem nulos.


-- 6.2 Status incoerentes com as datas (cada caso numa coluna)
SELECT
    COUNT(*) FILTER (WHERE order_status = 'delivered'
                       AND order_approved_at IS NULL)                AS delivered_sem_aprovacao,
    COUNT(*) FILTER (WHERE order_status = 'delivered'
                       AND order_delivered_carrier_date IS NULL)     AS delivered_sem_envio,
    COUNT(*) FILTER (WHERE order_status = 'delivered'
                       AND order_delivered_customer_date IS NULL)    AS delivered_sem_entrega,
    COUNT(*) FILTER (WHERE order_status = 'canceled'
                       AND order_delivered_carrier_date IS NOT NULL) AS canceled_com_envio,
    COUNT(*) FILTER (WHERE order_status = 'canceled'
                       AND order_delivered_customer_date IS NOT NULL) AS canceled_com_entrega
FROM raw.raw_orders;

-- Achado: delivered sem aprovação 14, sem envio 2, sem entrega 8;
--   canceled com envio 75, com entrega 6.
--   (Antes: 9 e 75, que somavam situações diferentes.)
--   Canceled com envio é plausível (cancelado depois de despachado, com
--   devolução). Canceled com entrega ao cliente é a incoerência de verdade.
-- Decisão: o status manda no grupo do pedido (bloco 1.3); a data
--   incoerente entra como −2 e o pedido sai do cálculo de SLA da etapa
--   afetada. Listar os casos no perfil.md.


-- 6.3 Datas fora de ordem (uma CTE com as datas convertidas)
WITH datas AS (
    SELECT
        order_id,
        order_purchase_timestamp::timestamp      AS compra,
        order_approved_at::timestamp             AS aprovacao,
        order_delivered_carrier_date::timestamp  AS envio,
        order_delivered_customer_date::timestamp AS entrega
    FROM raw.raw_orders
)
SELECT
    COUNT(*) FILTER (WHERE aprovacao < compra)  AS aprovacao_antes_da_compra,
    COUNT(*) FILTER (WHERE envio < aprovacao)   AS envio_antes_da_aprovacao,
    COUNT(*) FILTER (WHERE entrega < envio)     AS entrega_antes_do_envio,
    COUNT(*) FILTER (WHERE envio < compra)      AS envio_antes_da_compra
FROM datas;
-- Comparação com NULL dá NULL, e o FILTER não conta: pedidos sem uma das
-- datas não entram aqui (já estão na 6.1).

-- Achado: aprovação antes da compra 0; envio antes da aprovação 1.359;
--   entrega antes do envio 23; envio antes da compra 166.
--   1.359 é muito para tratar como erro (cerca de 1,4% dos delivered).
--   Ver a 6.3b antes de decidir.
-- Decisão (provisória):
--   Envio antes da compra (166) e entrega antes do envio (23): erro claro.
--   Flag etapa_inconsistente e fora da mediana/média da etapa afetada.
--   Envio antes da aprovação (1.359): decidir depois da 6.3b.


-- 6.3b Envio antes da aprovação: por forma principal e tamanho da folga
WITH forma AS (
    SELECT order_id, payment_type AS forma_principal
    FROM (
        SELECT
            order_id,
            payment_type,
            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY payment_value::numeric DESC, payment_sequential::int
            ) AS rn
        FROM raw.raw_order_payments
    ) r
    WHERE rn = 1
),
casos AS (
    SELECT
        o.order_id,
        EXTRACT(EPOCH FROM (o.order_approved_at::timestamp
                          - o.order_delivered_carrier_date::timestamp)) / 3600.0 AS horas_antes
    FROM raw.raw_orders o
    WHERE o.order_delivered_carrier_date::timestamp < o.order_approved_at::timestamp
)
SELECT
    COALESCE(f.forma_principal, 'sem pagamento')                     AS forma_principal,
    COUNT(*)                                                         AS pedidos,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY c.horas_antes)::numeric, 1)
                                                                     AS mediana_horas_antes,
    COUNT(*) FILTER (WHERE c.horas_antes <= 24)                      AS ate_24h_antes
FROM casos c
LEFT JOIN forma f ON f.order_id = c.order_id
GROUP BY 1
ORDER BY pedidos DESC;

-- Achado: dos 1.359 casos, 990 são de cartão (714 deles, 72%, com folga de
--   até 24 h; mediana de 6,2 h) e 288 de boleto (139, 48%, até 24 h;
--   mediana de 24,9 h); débito 45 e voucher 36. No cartão, a aprovação é praticamente imediata; um envio poucas
--   horas "antes" dela indica que a data de aprovação foi REGISTRADA depois
--   do fato, e não que a loja despachou sem pagamento.
-- Decisão: não é erro de operação, é atraso no registro da aprovação.
--   O tempo do vendedor (etapa 2) passa a ser medido de compra -> envio,
--   que não depende da data de aprovação. A etapa 1 (compra -> aprovação)
--   continua medida com a data de aprovação, e esses pedidos ganham a flag
--   aprovacao_registrada_depois. Os 166 com envio antes da compra seguem
--   como erro (flag etapa_inconsistente).


-- 6.4 Duração de cada etapa em dias, só nos delivered
--     CROSS JOIN LATERAL (VALUES ...) transforma as etapas em linhas,
--     para calcular as mesmas estatísticas de todas numa consulta só.
WITH datas AS (
    SELECT
        order_purchase_timestamp::timestamp      AS compra,
        order_approved_at::timestamp             AS aprovacao,
        order_delivered_carrier_date::timestamp  AS envio,
        order_delivered_customer_date::timestamp AS entrega,
        order_estimated_delivery_date::timestamp AS estimada
    FROM raw.raw_orders
    WHERE order_status = 'delivered'
),
etapas AS (
    SELECT e.etapa, e.dias
    FROM datas
    CROSS JOIN LATERAL (VALUES
        ('1. compra -> aprovação',  EXTRACT(EPOCH FROM (aprovacao - compra)) / 86400.0),
        ('2. aprovação -> envio',   EXTRACT(EPOCH FROM (envio - aprovacao))  / 86400.0),
        ('3. envio -> entrega',     EXTRACT(EPOCH FROM (entrega - envio))    / 86400.0),
        ('4. compra -> entrega',    EXTRACT(EPOCH FROM (entrega - compra))   / 86400.0),
        ('5. entrega - estimada',   (entrega::date - estimada::date)::numeric)
    ) AS e(etapa, dias)
)
SELECT
    etapa,
    COUNT(dias)                                                     AS pedidos_com_valor,
    ROUND(MIN(dias), 2)                                             AS minimo,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY dias)::numeric, 2) AS mediana,
    ROUND(AVG(dias), 2)                                             AS media,
    ROUND(MAX(dias), 2)                                             AS maximo,
    COUNT(*) FILTER (WHERE dias < 0)                                AS negativos
FROM etapas
GROUP BY etapa
ORDER BY etapa;
-- Na etapa 5, negativo = entregue ANTES da data estimada (não é erro);
-- positivo = atraso.

-- Achado: a média fica ACIMA da mediana em todas as etapas de duração:
--   etapa                   mediana   média
--   1. compra -> aprovação    0,01     0,43   (~15 min x ~10 h: ~40 vezes)
--   2. aprovação -> envio     1,82     2,80
--   3. envio -> entrega       7,10     9,33
--   4. compra -> entrega     10,22    12,56
--   5. entrega - estimada   -12,00   -11,88
--   Distribuições assimétricas à direita: poucos pedidos muito lentos
--   puxam a média. No dashboard, o "tempo típico" é a mediana; a média
--   só junto com um percentil alto (p90).
--   Na aprovação, a cauda é enorme: ver a 6.4b.
--   Negativos por etapa (só delivered): etapa 1 = 0, etapa 2 = 1.350,
--   etapa 3 = 23, etapa 4 = 0. Batem com a 6.3 (1.359 e 23 com todos os
--   status; os 9 que faltam na etapa 2 não são delivered).
--   Etapa 5: o pedido típico chega 12 dias ANTES do prazo; % entregue
--   depois da data estimada: 6,77% (6.534 de 96.470, 6.4c).


-- 6.4b Tempo até a aprovação por forma principal de pagamento (delivered)
WITH forma AS (
    SELECT order_id, payment_type AS forma_principal
    FROM (
        SELECT
            order_id,
            payment_type,
            ROW_NUMBER() OVER (
                PARTITION BY order_id
                ORDER BY payment_value::numeric DESC, payment_sequential::int
            ) AS rn
        FROM raw.raw_order_payments
    ) r
    WHERE rn = 1
),
aprovacao AS (
    SELECT
        o.order_id,
        EXTRACT(EPOCH FROM (o.order_approved_at::timestamp
                          - o.order_purchase_timestamp::timestamp)) / 3600.0 AS horas
    FROM raw.raw_orders o
    WHERE o.order_status = 'delivered'
      AND o.order_approved_at IS NOT NULL
)
SELECT
    f.forma_principal,
    COUNT(*)                                                               AS pedidos,
    ROUND(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY a.horas)::numeric, 1) AS mediana_horas,
    ROUND(AVG(a.horas)::numeric, 1)                                        AS media_horas,
    ROUND(PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY a.horas)::numeric, 1) AS p90_horas
FROM aprovacao a
JOIN forma f ON f.order_id = a.order_id
GROUP BY f.forma_principal
ORDER BY pedidos DESC;

-- Achado: boleto é a forma lenta: mediana de 29,1 h, média de 33,0 h e
--   p90 de 67,2 h, contra 0,3 h / 4,4 h / 21,1 h no cartão (voucher e
--   débito ficam perto do cartão na mediana).
--   Boleto é ~20% dos pedidos (19.177 de 96.463), mas responde por cerca de
--   64% da média de ~10,3 h da etapa 1. É ele que separa a média da
--   mediana: o boleto só é aprovado quando o cliente paga e o banco compensa.
--   Para o dashboard: SLA de aprovação sempre separado por forma de
--   pagamento (e o do boleto em dias úteis, depois da D_DATA).


-- (NOVA) 6.4c Entregues depois da data estimada (delivered com entrega)
SELECT
    COUNT(*)                                                                 AS delivered_com_entrega,
    COUNT(*) FILTER (WHERE order_delivered_customer_date::date
                         > order_estimated_delivery_date::date)              AS atrasados,
    ROUND(COUNT(*) FILTER (WHERE order_delivered_customer_date::date
                               > order_estimated_delivery_date::date) * 100.0
          / COUNT(*), 2)                                                     AS pct_atrasados
FROM raw.raw_orders
WHERE order_status = 'delivered'
  AND order_delivered_customer_date IS NOT NULL;

-- Achado: 6,77% dos delivered (6.534 de 96.470) chegaram depois da data
--   estimada. A mediana de −12 dias mostra que a data estimada é folgada:
--   o pedido típico chega bem antes dela.


-- ==========================================================
-- BLOCO 7 – APROVAÇÃO
-- ==========================================================

-- 7.1 Taxa de aprovação no período de análise (01/2017 a 08/2018)
--     Aprovado = tem data de aprovação OU chegou a ser entregue
--     (os 14 delivered sem aprovação foram aprovados; falta o registro).
WITH periodo AS (
    SELECT *
    FROM raw.raw_orders
    WHERE order_purchase_timestamp::timestamp >= '2017-01-01'
      AND order_purchase_timestamp::timestamp <  '2018-09-01'
)
SELECT
    COUNT(*)                                                         AS pedidos,
    COUNT(*) FILTER (WHERE order_approved_at IS NOT NULL
                        OR order_status = 'delivered')               AS aprovados,
    ROUND(COUNT(*) FILTER (WHERE order_approved_at IS NOT NULL
                              OR order_status = 'delivered') * 100.0
          / COUNT(*), 2)                                             AS taxa_aprovacao_pct
FROM periodo;

-- Achado: taxa de aprovação no período = 99,88% (98.971 de 99.092 pedidos).
--   Os 121 não aprovados são, na maioria, cancelados antes da aprovação.
--
-- Respostas do bloco 7:
--   Existe recusa no Olist? Não. A base só tem pedidos já feitos, e a
--   tabela de pagamentos não tem status de autorização: não há tentativa
--   recusada.
--   Os 160 sem aprovação: 141 canceled, 14 delivered e 5 created (6.1).
--   Os 14 delivered foram aprovados e só não têm o registro; os outros
--   nunca chegaram a ser aprovados (boleto não pago, pedido abandonado ou
--   cancelado antes da aprovação).
--   Definição: pedido aprovado = pagamento confirmado (data de aprovação
--   preenchida) ou pedido entregue.
--   Fórmula: taxa de aprovação = pedidos aprovados / pedidos criados no
--   período, por mês da data de compra.
--   Limite (para o README): a taxa mede a CONFIRMAÇÃO DO PAGAMENTO DO
--   PEDIDO (cartão autorizado, boleto pago), não a taxa de autorização de
--   transações. Como o Olist não registra tentativas recusadas, ela fica
--   perto de 100%. A aprovação de autorização é analisada na seção de
--   teste A/B, com dados sintéticos.