# Perfil dos dados – Olist (etapa 1)

Fonte: `sql/01_perfil.sql`, rodado na camada `raw` (5 tabelas: `orders`, `order_payments`, `order_items`, `customers`, `sellers`). Cada linha abaixo traz o achado, o número que o sustenta e a decisão que a staging (etapa 3) e o modelo (etapa 4) seguem.

## Resumo das decisões

| # | Decisão | Onde se aplica |
| --- | --- | --- |
| 1 | Período de análise de **01/2017 a 08/2018**; os 349 pedidos de fora saem da staging (fica com **99.092**) | Staging |
| 2 | Grão da linha de pagamento: **um meio de pagamento usado no pedido**, chave `(order_id, payment_sequential)` | Modelo (fato de pagamento) |
| 3 | "Quantos pedidos" = `COUNT(DISTINCT order_id)`; nunca contar linhas de pagamento como pedidos | Medidas |
| 4 | Forma de pagamento do pedido = **forma de maior valor**; nunca usar `payment_sequential = 1` | Staging e modelo |
| 5 | `not_defined` (3 linhas, R$ 0,00, pedidos cancelados): manter, forma "não informado" (−2) | Dimensão forma de pagamento |
| 6 | Valor zero: manter, com flag `valor_zero` | Staging |
| 7 | Parcela zero (2 linhas de cartão, R$ 188,63): corrigir para 1, com flag `parcelas_corrigida` | Staging |
| 8 | Cliente = `customer_unique_id`; a região vem do `customer_id` de cada pedido | Modelo (etapa 4 decide SCD 2 ou região no pedido) |
| 9 | **TPV = valor pago** dos pedidos fora de `canceled` e `unavailable`; o valor desses dois vira a métrica "valor cancelado" | Medidas |
| 10 | Datas nulas: −1 quando o status explica o nulo, −2 quando não explica (tabela no bloco 6) | Dimensão data |
| 11 | Tempo do vendedor medido de **compra → envio** (a data de aprovação é registrada com atraso) | Staging e medidas |
| 12 | Durações negativas por erro (envio antes da compra, entrega antes do envio): flag `etapa_inconsistente`, fora da mediana e da média | Staging |
| 13 | Tempo típico = **mediana**; média só junto com o p90. SLA de aprovação sempre por forma de pagamento | Dashboard |
| 14 | Taxa de aprovação = pedidos aprovados ÷ pedidos criados, por mês de compra; aprovado = data de aprovação preenchida ou pedido entregue | Medidas |

## Bloco 1 – Volume e período

| Achado | Número | Decisão |
| --- | --- | --- |
| Período das compras | 04/09/2016 21:15:19 a 17/10/2018 17:30:18 | — |
| Meses com menos de 15% da mediana mensal | 2016-09 (4), 2016-10 (324), 2016-11 (0), 2016-12 (1), 2018-09 (16), 2018-10 (4): **349 pedidos** | Corte na staging e nos gráficos: período de 01/2017 a 08/2018 (20 meses), **99.092 pedidos** |
| 2016-11 não tem nenhum pedido | 0 (só aparece com `generate_series`) | Toda série mensal ou diária parte de um calendário completo, não do `GROUP BY` |
| Últimos meses incompletos | % entregues: 2018-09 = 0%, 2018-10 = 0% | Fim do arquivo, não queda real. Atenção: 2018-07 e 2018-08 também tiveram menos tempo para entregar; o SLA desses meses tende a parecer mais rápido |
| Status dos pedidos | delivered 96.478 (97,02%) · shipped 1.107 · canceled 625 · unavailable 609 · invoiced 314 · processing 301 · created 5 · approved 2 | Três grupos: **finalizado** (delivered), **em andamento** (created, approved, invoiced, processing, shipped), **cancelado/indisponível** (canceled, unavailable). Só os finalizados entram no SLA de entrega |
| Linhas por forma de pagamento | credit_card 76.795 (73,92%) · boleto 19.784 (19,04%) · voucher 5.775 (5,56%) · debit_card 1.529 (1,47%) · not_defined 3 | Contagem de **linhas**, não de pedidos: o voucher aparece inflado |
| `not_defined` | 3 linhas, R$ 0,00, pedidos `canceled`, sem outro pagamento | Manter e mapear para "não informado" (−2); apagar criaria 3 pedidos sem pagamento |

## Bloco 2 – Grão de `order_payments`

| Achado | Número | Decisão |
| --- | --- | --- |
| Linhas x pedidos | 103.886 linhas, **99.440 pedidos** | "Quantos pedidos" = `COUNT(DISTINCT order_id)` |
| Linhas a mais | 4.446 = pagamentos adicionais além do primeiro de cada pedido | Não é parcela (as parcelas estão em `payment_installments`; um cartão em 10x é uma linha só) e não é o número de pedidos com mais de um pagamento |
| Chave da tabela | 0 pares `(order_id, payment_sequential)` repetidos | Grão: **um meio de pagamento usado no pedido** |
| Pagamentos por pedido | 1 pagamento: 96.479 (97,0%) · mais de 1: 2.961 (3,0%); máximo de 29 | — |
| Pedidos com 3 ou mais pagamentos | 579: 376 credit_card + voucher (65%), 203 só voucher (35%) | O cartão aparece como complemento do voucher. Forma do pedido = forma de **maior valor** |
| Combinações de forma no pedido | Uma forma só: 97,74%. credit_card + voucher: 2.245 (2,26%). credit_card + debit_card: 1. Boleto nunca aparece combinado | — |
| `payment_sequential` | 80 pedidos (82 linhas) começam em 2; nenhum buraco nem repetição. Na conciliação, 79 batem e 1 está sem item | Só numeração: o dinheiro está todo lá. Não corrigir; nunca usar `sequential = 1` como regra |
| Valor zero | 9 linhas: voucher 6, not_defined 3 | Manter, flag `valor_zero` (não muda o TPV) |
| Parcela zero | 2 linhas de credit_card, R$ 188,63, pedidos delivered | Corrigir para 1, flag `parcelas_corrigida`; apagar tiraria dinheiro do pedido |

## Bloco 3 – Clientes

| Achado | Número | Decisão |
| --- | --- | --- |
| `customer_id` em `orders` | 99.441 linhas, 99.441 distintos | `customer_id` é o "cliente daquele pedido", não a pessoa |
| Pessoas | **96.096** `customer_unique_id` distintos; 3.345 linhas a mais (pedidos de recompra) | Chave de negócio da dimensão cliente: `customer_unique_id` |
| Recompra | 1 pedido: 93.099 (96,88%) · 2 ou mais: 2.997 (3,12%); máximo de 17 pedidos | Recompra é rara: no máximo um indicador, não uma página |
| Mudança de endereço | 39 pessoas com mais de uma UF e 122 com mais de uma cidade, entre 2.997 recorrentes | SCD 1 não serve (reescreveria pedidos antigos). Etapa 4 escolhe entre SCD 2 e região como atributo do pedido; impacto no TPV por região é mínimo |

## Bloco 4 – Integridade

| Achado | Número | Decisão |
| --- | --- | --- |
| `order_id` único em `orders` | 99.441 linhas, 99.441 distintos | `order_id` é a chave de `orders` |
| Pedido sem pagamento | 1: `bfbd0f9bdef84302105ad712db648a6c`, delivered, comprado em 15/09/2016 | Anomalia; cai no período cortado, então a staging fica sem pedido sem pagamento |
| Pagamento sem pedido | 0 | — |
| Pedidos sem item | **775**: unavailable 603 (77,81%), canceled 164, created 5, invoiced 2, shipped 1. Todos têm pagamento: R$ 162.591,95 (unavailable R$ 124.339,02; canceled R$ 37.337,87) | Ficam na base e entram na contagem de pedidos e na taxa de aprovação. Fora das métricas por vendedor (vendedor −3). O shipped sem item é anomalia |
| Item com vendedor inexistente | 0 | — |
| Pedido com cliente inexistente | 0 | — |

## Bloco 5 – Conciliação pedido x itens

Pagamentos e itens agregados por pedido **antes** do join (juntar linha a linha multiplicaria as somas).

| Achado | Número | Decisão |
| --- | --- | --- |
| Classes | bate 98.362 (98,91%) · sem item 775 (0,78%) · pago a mais 264 (0,27%, +R$ 3.070,14) · pago a menos 39 (0,04%, −R$ 199,08) · sem pagamento 1. Total: 99.441 | — |
| Onde está o "pago a mais" | Cartão: 1x = 3 pedidos; 2-3x = 48; 4-6x = 96; 7x ou mais = 104. Boleto: 14 (8 a mais, 6 a menos). Débito: 7 (todos a menos). Voucher: 5 | A diferença aparece com o parcelamento |
| % que não bate por parcelas (cartão, pagamento único) | 1x 0,03% · 2x 0,11% · 3x 0,34% · 6x 0,84% · 7x 1,07% · 10x 0,82% | Cresce com as parcelas |
| Tamanho da diferença entre os que não batem | 2x +2,93% · 6x +8,35% · 10x +11,29% · 12x +15,50% · 20x a 24x: +24% a +29%; 1x: −5,97% | **Juros do parcelamento cobrados do comprador**: regra de negócio, não erro |
| 10 maiores diferenças | Todas de cartão, pedidos delivered, de 5 a 24 parcelas (maioria em 10x); a maior é +R$ 182,81 | Confirma a conclusão acima |
| Valor do pedido no dashboard | — | **TPV = valor pago** (o que passou pelo meio de pagamento, com juros). Valor dos itens fica como "valor de venda", para comparar |

## Bloco 6 – Datas

### Nulos por status

| Status | Pedidos | Aprovação nula | Envio nulo | Entrega nula |
| --- | --- | --- | --- | --- |
| approved | 2 | 0 | 2 | 2 |
| canceled | 625 | 141 | 550 | 619 |
| created | 5 | 5 | 5 | 5 |
| delivered | 96.478 | 14 | 2 | 8 |
| invoiced | 314 | 0 | 314 | 314 |
| processing | 301 | 0 | 301 | 301 |
| shipped | 1.107 | 0 | 0 | 1.107 |
| unavailable | 609 | 0 | 609 | 609 |
| **Total** | **99.441** | **160** | **1.783** | **2.965** |

Data estimada: nenhum nulo.

**Regra de exceção para a D_DATA:**

| Coluna | −1 "não se aplica" | −2 "não informado" |
| --- | --- | --- |
| Aprovação | created, canceled, unavailable | delivered, shipped, invoiced, processing, approved |
| Envio | created, approved, invoiced, processing, canceled, unavailable | shipped, delivered |
| Entrega | tudo que não é delivered | delivered |

### Incoerências e datas fora de ordem

| Achado | Número | Decisão |
| --- | --- | --- |
| Delivered sem data | sem aprovação 14 · sem envio 2 · sem entrega 8 | O status manda; a data entra como −2 e o pedido sai do SLA da etapa afetada |
| Canceled com data | com envio 75 (plausível: cancelado depois de despachado) · com entrega 6 (incoerente) | Os 6 ficam listados como anomalia |
| Aprovação antes da compra | 0 | — |
| Envio antes da aprovação | **1.359**: cartão 990 (714 com folga de até 24 h; mediana 6,2 h), boleto 288 (mediana 24,9 h), débito 45, voucher 36 | Não é envio sem pagamento: a **data de aprovação é registrada depois do fato**. Tempo do vendedor medido de compra → envio; flag `aprovacao_registrada_depois` |
| Envio antes da compra | 166 | Erro: flag `etapa_inconsistente` |
| Entrega antes do envio | 23 | Erro: flag `etapa_inconsistente` |

### Duração das etapas (dias, só delivered)

| Etapa | Mediana | Média | Máximo | Negativos |
| --- | --- | --- | --- | --- |
| Compra → aprovação | 0,01 (~15 min) | 0,43 (~10 h) | 30,89 | 0 |
| Aprovação → envio | 1,82 | 2,80 | 125,76 | 1.350 |
| Envio → entrega | 7,10 | 9,33 | 205,19 | 23 |
| Compra → entrega | 10,22 | 12,56 | 209,63 | 0 |
| Entrega − estimada | −12,00 | −11,88 | 188,00 | 88.644 (antes do prazo) |

- A média fica acima da mediana em todas as etapas: distribuições **assimétricas à direita**. No dashboard, o tempo típico é a mediana; a média só aparece com o p90.
- **Aprovação por forma de pagamento:** boleto tem mediana de 29,1 h, média de 33,0 h e p90 de 67,2 h; cartão, 0,3 h, 4,4 h e 21,1 h. O boleto é ~20% dos pedidos e responde por ~64% da média de ~10 h. SLA de aprovação sempre separado por forma; o do boleto em dias úteis (depois da D_DATA).
- **Atraso de entrega:** 6,77% dos delivered (6.534 de 96.470) chegaram depois da data estimada. A estimativa é folgada: o pedido típico chega 12 dias antes.

## Bloco 7 – Aprovação

| Pergunta | Resposta |
| --- | --- |
| Existe recusa no Olist? | Não. A base só tem pedidos já feitos, e a tabela de pagamentos não tem status de autorização |
| O que são os 160 pedidos sem aprovação? | 141 canceled, 14 delivered e 5 created. Os 14 delivered foram aprovados e só não têm o registro; os outros nunca chegaram a ser aprovados |
| Definição de pedido aprovado | Data de aprovação preenchida **ou** pedido entregue |
| Fórmula | Taxa de aprovação = pedidos aprovados ÷ pedidos criados no período, por mês da data de compra |
| Valor no período | **99,88%** (98.971 de 99.092) |
| Limite (para o README) | A taxa mede a **confirmação do pagamento do pedido** (cartão autorizado, boleto pago), não a taxa de autorização de transações. Como o Olist não registra tentativas recusadas, ela fica perto de 100%. A aprovação de autorização é analisada na seção de teste A/B, com dados sintéticos |

## Anomalias registradas

- 1 pedido delivered sem pagamento (`bfbd0f9bdef84302105ad712db648a6c`, fora do período de análise).
- 1 pedido shipped sem item.
- 14 delivered sem data de aprovação, 2 sem data de envio e 8 sem data de entrega.
- 6 canceled com data de entrega ao cliente.
- 166 pedidos com envio antes da compra e 23 com entrega antes do envio.

## Etapa 2: perfil estatístico (notebook e conclusões)

### Fechamento

1. **Valor do pedido:** distribuição muito assimétrica. Pedido típico = mediana de R$ 105,28 (IQR de R$ 61,99 a R$ 176,71); a média de R$ 160,22 é puxada pela cauda. Os 7,9% de pedidos acima de R$ 348,79 somam 34% do valor: são compras legítimas e ficam na base.
2. **Forma de pagamento:** o valor difere entre formas, mas o efeito é desprezível (ε² = 0,009). Cartão tem o pedido típico mais caro (R$ 109,50), associado ao parcelamento.
3. **Região:** efeito pequeno (ε² = 0,013). Norte e Nordeste têm os pedidos mais caros (medianas de R$ 142,49 e R$ 130,00); hipótese: frete.
4. **Forma x região:** associação muito fraca (V de Cramér = 0,026). O boleto pesa um pouco mais no Sul (23,4%) e menos no Nordeste (18,2%).
5. **Correlações:** parcelas x valor moderada (ρ = 0,46); tempo de aprovação x valor desprezível. A demora é explicada pela forma de pagamento, não pelo valor.

**Lição para o projeto:** com 97 mil pedidos, quase tudo dá p < 0,001. Quem diz se uma diferença importa é o tamanho do efeito (ε², V de Cramér, r).

## Etapa 3: Aplicação na staging

As decisões deste documento estão aplicadas no `sql/03_staging.sql`, que cria o schema `stg` com 7 tabelas tipadas, no grão da origem: `uf_regiao`, `pedidos`, `clientes`, `itens_pedido`, `pagamentos`, `pagamentos_pedido` e `vendedores`. A staging é feita com tabelas (`CREATE TABLE ... AS SELECT`, seguido de `ANALYZE`), e não com views, para que as etapas seguintes leiam colunas já tipadas e com estatísticas. As chaves primárias funcionam como conferência: a carga falha se houver duplicata. Daqui em diante, nada lê a camada raw.

- **Período e filtros:** `stg.pedidos` tem os 99.092 pedidos de 01/2017 a 08/2018; pagamentos e itens são filtrados pelos mesmos pedidos. Clientes, vendedores e `uf_regiao` ficam completos.
- **Nomes de colunas:** seguem uma convenção de prefixos: `id_` (identificador), `dt_` (data), `vl_` (valor), `qt_` (quantidade), `nr_` (número ou duração), `fl_` (flag), `ds_` (descrição), `sg_` (sigla) e `st_` (status).
- **Durações:** em dias, com 4 casas decimais, calculadas a partir dos timestamps. A exceção é `nr_dias_previsto_entrega` (entrega ao cliente − data prevista), em dias inteiros, porque a data prevista não tem hora.
- **Flags de datas** (`fl_aprovacao_registrada_depois`, `fl_etapa_inconsistente`, `fl_entregue_com_atraso`): `FALSE` significa "não marcado", e não "conferido e OK". Quando uma das datas da comparação é nula, a flag também vale `FALSE`.

## Limites para o README

- **Taxa de aprovação:** mede confirmação de pagamento do pedido, não autorização (ver bloco 7).
- **Valor pago x valor dos itens:** no cartão parcelado, o valor pago pode incluir juros e superar preço + frete: 264 pedidos (0,27%), R$ 3.070,14 no total.
- **Datas de aprovação:** em 1.359 pedidos, a aprovação foi registrada depois do envio; o tempo do vendedor é medido a partir da compra.
- **Meses recentes:** os pedidos de 2018-07 e 2018-08 tiveram menos tempo para ser entregues, o que pode fazer o SLA desses meses parecer menor.
