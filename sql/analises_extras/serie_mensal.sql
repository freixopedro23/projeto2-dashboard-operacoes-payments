-- =====================================================================
-- Análise extra: série mensal de pedidos (Tanimura, cap. 3 – séries temporais)
-- Projeto 2 – Dashboard de operações de Payments (Olist)
--
-- Objetivo: volume de pedidos, faturamento e ticket médio por mês, com
-- variação mês a mês e média móvel de 3 meses.
--
-- Decisões (detalhes em docs/analises_extras.md):
--   * Só pedidos aprovados (stg.pedidos.fl_aprovado): o filtro tira 121 de
--     99.092 pedidos (cerca de 0,12%).
--   * O INNER JOIN com stg.pagamentos não perde nenhum pedido (conferido:
--     0 pedidos sem pagamento).
--   * Recorte: jan/2017 a ago/2018 (20 meses seguidos, sem buracos).
--     jan/2017 começa em 05/01 (plataforma em rampa); a série termina em
--     29/08/2018.
--   * O calendário com generate_series protege contra meses sem pedido,
--     caso o recorte mude.
--   * Médias móveis saem NULL enquanto a janela não tem 3 meses.
--   * Ticket móvel ponderado: soma do faturamento dos 3 meses dividida
--     pela soma dos pedidos dos 3 meses (não é a média dos tickets).
-- =====================================================================

WITH calendario_mensal AS (
    SELECT
        generate_series(
            '2017-01-01'::date,
            '2018-08-01'::date,
            '1 month'::interval
        )::date AS mes_referencia
),
metricas_mensais AS (
    SELECT
        DATE_TRUNC('month', pe.dt_pedido)::date AS mes_referencia,
        COUNT(DISTINCT pe.id_pedido) AS volume_pedidos,
        SUM(pa.vl_pagamento) AS faturamento_total,
        SUM(pa.vl_pagamento) / NULLIF(COUNT(DISTINCT pe.id_pedido), 0) AS ticket_medio
    FROM stg.pedidos pe
    INNER JOIN stg.pagamentos pa
        ON pe.id_pedido = pa.id_pedido
    WHERE pe.fl_aprovado
      AND pe.dt_pedido >= '2017-01-01'
      AND pe.dt_pedido < '2018-09-01'
    GROUP BY 1
),
serie_consolidada AS (
    SELECT
        c.mes_referencia,
        COALESCE(m.volume_pedidos, 0) AS volume_pedidos,
        COALESCE(m.faturamento_total, 0) AS faturamento_total,
        m.ticket_medio
    FROM calendario_mensal c
    LEFT JOIN metricas_mensais m
        ON c.mes_referencia = m.mes_referencia
)
SELECT
    mes_referencia,
    EXTRACT(YEAR FROM mes_referencia)::int AS ano_pedido,
    EXTRACT(MONTH FROM mes_referencia)::int AS mes_pedido,
    volume_pedidos,
    ROUND(
        (volume_pedidos - LAG(volume_pedidos) OVER (ORDER BY mes_referencia)) * 100.0
        / NULLIF(LAG(volume_pedidos) OVER (ORDER BY mes_referencia), 0),
        2
    ) AS var_mom_volume_pct,
    CASE
        WHEN COUNT(*) OVER (
            ORDER BY mes_referencia
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        ) = 3
        THEN ROUND(
            AVG(volume_pedidos) OVER (
                ORDER BY mes_referencia
                ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
            ),
            2
        )
        ELSE NULL
    END AS media_movel_volume_3m,
    ROUND(faturamento_total::numeric, 2) AS faturamento_total,
    ROUND(ticket_medio::numeric, 2) AS ticket_medio,
    ROUND(
        ((ticket_medio - LAG(ticket_medio) OVER (ORDER BY mes_referencia)) * 100.0
        / NULLIF(LAG(ticket_medio) OVER (ORDER BY mes_referencia), 0))::numeric,
        2
    ) AS var_mom_ticket_pct,
    CASE
        WHEN COUNT(*) OVER (
            ORDER BY mes_referencia
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        ) = 3
        THEN ROUND(
            (
                SUM(faturamento_total) OVER (
                    ORDER BY mes_referencia
                    ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
                )
                / NULLIF(
                    SUM(volume_pedidos) OVER (
                        ORDER BY mes_referencia
                        ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
                    ),
                    0
                )
            )::numeric,
            2
        )
        ELSE NULL
    END AS media_movel_ticket_3m
FROM serie_consolidada
ORDER BY mes_referencia;

-- Conferência (resultado de 06/12/2026):
--   fev/2017 var_mom_volume_pct = 122,53 | mar/2017 media_movel_volume_3m = 1752,33
--   nov/2017 var_mom_volume_pct = 62,88  | nov/2017 media_movel_volume_3m = 5480,67
--   dez/2017 var_mom_volume_pct = -24,80 | ago/2018 media_movel_volume_3m = 6305,67
--   mar/2017 media_movel_ticket_3m = 167,33
