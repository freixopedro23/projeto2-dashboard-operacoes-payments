-- =====================================================================
-- Análise extra: retenção mensal por coorte de 1ª compra
-- (Tanimura, cap. 4 – análise de coortes)
-- Projeto 2 – Dashboard de operações de Payments (Olist)
--
-- Objetivo: para cada coorte (mês da 1ª compra aprovada), o % de clientes
-- que voltou a comprar em cada mês seguinte.
--
-- Decisões (detalhes em docs/analises_extras.md):
--   * Cliente = customer_unique_id (stg.clientes.id_cliente_unico). No Olist,
--     o customer_id muda a cada pedido e não identifica a pessoa.
--   * Só pedidos aprovados, de jan/2017 a ago/2018.
--   * Um cliente conta uma vez por mês (pares cliente-mês distintos).
--   * Período em meses = anos * 12 + meses de AGE(mes_pedido, mes_coorte).
--   * Grade completa: cada coorte recebe todos os períodos de 0 até o último
--     período observável (último mês da série menos o mês da coorte).
--     Períodos sem compra aparecem com 0; períodos que ainda não
--     aconteceram não aparecem.
--   * Retenção = clientes ativos no período / clientes do período 0.
-- =====================================================================

WITH pedidos_clientes AS (
    SELECT DISTINCT
        cl.id_cliente_unico,
        DATE_TRUNC('month', pe.dt_pedido)::date AS mes_pedido
    FROM stg.pedidos pe
    INNER JOIN stg.clientes cl
        ON pe.id_cliente = cl.id_cliente
    WHERE pe.fl_aprovado
      AND pe.dt_pedido >= '2017-01-01'
      AND pe.dt_pedido < '2018-09-01'
),
coortes AS (
    SELECT
        id_cliente_unico,
        MIN(mes_pedido) AS mes_coorte
    FROM pedidos_clientes
    GROUP BY id_cliente_unico
),
grade_coortes AS (
    SELECT
        c.mes_coorte,
        gs.periodo_meses
    FROM (SELECT DISTINCT mes_coorte FROM coortes) c
    CROSS JOIN (SELECT MAX(mes_pedido) AS ultimo_mes FROM pedidos_clientes) u
    CROSS JOIN LATERAL generate_series(
        0,
        (
            EXTRACT(YEAR FROM AGE(u.ultimo_mes, c.mes_coorte)) * 12
            + EXTRACT(MONTH FROM AGE(u.ultimo_mes, c.mes_coorte))
        )::int
    ) AS gs(periodo_meses)
),
atividade_mensal AS (
    SELECT
        c.mes_coorte,
        (
            EXTRACT(YEAR FROM AGE(p.mes_pedido, c.mes_coorte)) * 12
            + EXTRACT(MONTH FROM AGE(p.mes_pedido, c.mes_coorte))
        )::int AS periodo_meses,
        COUNT(DISTINCT p.id_cliente_unico) AS clientes_ativos
    FROM coortes c
    INNER JOIN pedidos_clientes p
        ON c.id_cliente_unico = p.id_cliente_unico
    GROUP BY 1, 2
),
serie_completa AS (
    SELECT
        g.mes_coorte,
        g.periodo_meses,
        COALESCE(a.clientes_ativos, 0) AS clientes_ativos
    FROM grade_coortes g
    LEFT JOIN atividade_mensal a
        ON g.mes_coorte = a.mes_coorte
       AND g.periodo_meses = a.periodo_meses
)
SELECT
    mes_coorte,
    periodo_meses,
    FIRST_VALUE(clientes_ativos) OVER w AS tamanho_coorte,
    clientes_ativos,
    ROUND(
        clientes_ativos * 100.0
        / NULLIF(FIRST_VALUE(clientes_ativos) OVER w, 0),
        2
    ) AS taxa_retencao_pct
FROM serie_completa
WINDOW w AS (
    PARTITION BY mes_coorte
    ORDER BY periodo_meses
)
ORDER BY mes_coorte, periodo_meses;

-- Conferência esperada: jan/2017 com 20 linhas (períodos 0 a 19),
-- fev/2017 com 19 linhas e ago/2018 com 1 linha (só o período 0).
-- Coorte de jan/2017: 765 clientes; período 12 = 6 clientes (0,78%).
