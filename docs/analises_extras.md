# Análises extras

Duas análises feitas com a staging do projeto (schema `stg`), como prática dos capítulos 3 (séries temporais) e 4 (coortes) do livro *SQL para Análise de Dados* (Cathy Tanimura). As consultas estão em `sql/analises_extras/`.

## Decisões e conferências (valem para as duas)

- Só pedidos aprovados (`fl_aprovado`): o filtro tira 121 de 99.092 pedidos (cerca de 0,12%).
- O `INNER JOIN` com `stg.pagamentos` não perde nenhum pedido: 0 pedidos sem pagamento.
- Recorte de jan/2017 a ago/2018: 20 meses seguidos, sem buracos.
- jan/2017 começa em 05/01, com a plataforma em rampa (799 pedidos).
- A série termina em 29/08/2018; agosto fica na análise, com volume parecido com o de julho.

## 1. Série mensal: volume, faturamento e ticket médio

Consulta: `sql/analises_extras/serie_mensal.sql`

Ao longo dos 20 meses analisados (jan/2017 a ago/2018), o faturamento cresceu impulsionado pela expansão do volume de pedidos (estabilizando-se na faixa de 6 mil pedidos/mês em 2018), enquanto o ticket médio permaneceu estável. O salto superior a +100% em fev/2017 reflete o início parcial de jan/2017 (registros a partir do dia 05, com 799 pedidos na fase de rampa da plataforma), e não um ganho orgânico repentino. Já o pico de 7.535 pedidos em nov/2017 é um efeito sazonal real da Black Friday, suavizado pela média móvel de 3 meses para evidenciar a tendência estrutural.

## 2. Retenção por coorte de 1ª compra

Consulta: `sql/analises_extras/retencao_coortes.sql`

Ter menos de 1% dos clientes retornando a partir do período 1 indica que o Olist opera como um marketplace de compras pontuais (baixo LTV recorrente), exigindo que a margem do primeiro pedido cubra o CAC e tornando o crescimento dependente da aquisição contínua de novos compradores. O aparente aumento para 0,78% no período 12 da coorte de jan/2017 não representa um ciclo real de recompra anual, mas apenas ruído estatístico gerado pelo denominador pequeno da safra inicial (somente 6 clientes retornando). Comparando todas as coortes entre jan/2017 e ago/2018, nenhuma safra retém estruturalmente mais que as outras — inclusive a coorte de nov/2017 (Black Friday) converge para o mesmo patamar residual abaixo de 0,5% logo após o mês de aquisição.
