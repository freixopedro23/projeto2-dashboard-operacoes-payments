# Modelo Estrela (Etapa 4)

Desenho do data warehouse (schema `dw`) do Projeto 2. Parte da staging (`sql/03_staging.sql`) e das decisões do `docs/perfil.md`. A construção física, com PKs, FKs e surrogate keys, é a etapa 6.

## Perguntas de negócio → fato, data e medida

| Pergunta de negócio | Fato | Data que filtra | Medida |
| --- | --- | --- | --- |
| TPV do mês | Pagamento | aprovação | `SUM(vl_pagamento)` |
| TPV por forma de pagamento e faixa de parcelas | Pagamento | aprovação | `SUM(vl_pagamento)`, pela `DIM_FORMA_PARCELA` |
| Pedidos do mês | SLA | compra | `COUNT(*)` |
| Taxa de aprovação do mês | SLA | compra | `SUM(fl_aprovado) / COUNT(*)` |
| Tempo até a aprovação, por forma de pagamento | SLA | compra | mediana de `nr_dias_aprovacao` |
| Tempo do vendedor (compra → envio) | SLA | compra | mediana de `nr_dias_envio` |
| % de pedidos postados no prazo, por vendedor | SLA | compra | `SUM(fl_envio_no_prazo) / COUNT(*)` dos pedidos enviados, pela `DIM_VENDEDOR` |
| Tempo total de entrega | SLA | compra | mediana de `nr_dias_entrega` |
| % entregue com atraso no mês | SLA | entrega | `SUM(fl_entregue_com_atraso) / COUNT(*)` dos pedidos entregues |

- **Taxa de aprovação pela data de compra:** o denominador são todos os pedidos criados no mês, inclusive os nunca aprovados. A única data que existe para todos é a de compra.
- **Tempos pela data de compra:** cada mês mostra o tempo dos pedidos feitos naquele mês (uma coorte). Limite: nos meses mais recentes, só os pedidos rápidos já chegaram, e o tempo parece menor do que é (registrado no `perfil.md`).
- **Atraso pela data de entrega:** o atraso só existe para pedidos entregues, e o mês em que ele aparece é o da entrega.

## Decisão 1: Grão

- **Duas fatos.**
- **`FATO_PAGAMENTO` — fato transacional.** Uma linha por **meio de pagamento usado no pedido**, identificada por `(id_pedido, nr_sequencial_pagamento)`. Um pagamento acontece uma vez e não muda, então é transacional. As parcelas são uma coluna (`qt_parcelas`): um cartão em 10x é uma linha só.
- **`FATO_SLA_PEDIDO` — snapshot acumulativo.** Uma linha por **pedido**, identificada por `id_pedido`, com uma coluna de data para cada marco (compra, aprovação, envio, entrega e prevista) e as durações entre eles. O pedido passa por etapas, e a linha registra cada marco quando ele acontece.

## Decisão 2: Contagem

- **`FATO_PAGAMENTO`:** pedidos = `COUNT(DISTINCT id_pedido)`, porque o grão é o meio de pagamento e um pedido pode ter vários (voucher + cartão). `COUNT(*)` conta linhas de pagamento.
- **`FATO_SLA_PEDIDO`:** pedidos = `COUNT(*)`, porque cada linha já é um pedido. O `DISTINCT` seria desnecessário.
- **Regra geral:** `COUNT(*)` conta o grão. Quando a coisa contada está acima do grão, usa-se `COUNT(DISTINCT` do identificador`)`. No Power BI: `COUNTROWS` x `DISTINCTCOUNT`.

## Decisão 3: Data role-playing

- **Uma única `DIM_DATA`**, com smart key `YYYYMMDD`, de 01/01/2017 a 31/12/2018, mais a linha **−2** (não informado), com atributos nulos. Antes da etapa 6, conferir na staging que nenhuma data de entrega ou prevista passa de 31/12/2018.
- **Atributos:** dia, mês, nome do mês, trimestre, ano, dia da semana, fim de semana, feriado nacional (e qual), dia sem expediente bancário, dia útil e flag de YTD. Os feriados móveis saem da Páscoa, calculados no script da etapa 5. A regra de dia útil existe só na `DIM_DATA`.
- **Papéis:**
  - `FATO_PAGAMENTO`: `sk_data_aprovacao`. O Olist não tem data de pagamento, então a data vem do pedido. A escolha da aprovação faz o TPV contar o dinheiro confirmado. Efeito: um boleto pago dias depois da compra entra no mês da aprovação.
  - `FATO_SLA_PEDIDO`: `sk_data_compra`, `sk_data_aprovacao`, `sk_data_envio`, `sk_data_entrega` e `sk_data_prevista`.
- **No Power BI:** uma relação ativa por fato (a data de aprovação no pagamento; a data de compra no SLA) e as outras inativas, ativadas com `USERELATIONSHIP` dentro do `CALCULATE` nas medidas que precisam delas.

## Decisão 4: Categorias de exceção

- **Datas nulas:** −1 (não se aplica) quando o status explica o nulo; −2 (não informado) quando não explica. A regra por coluna e status está no `perfil.md` (bloco 6).
- **Pedido sem item → vendedor −3** (não encontrado): o pedido existe, mas a busca pelo vendedor não encontra item.
- **Forma `not_defined` → −2** (não informado), como decidido no perfil.
- Todas as dimensões têm as linhas −1, −2 e −3, para que toda chave da fato encontre correspondência e os joins sejam sempre `INNER`.

## Decisão 5: Dimensões

| Dimensão | Tipo | Chave de negócio | Atributos principais |
| --- | --- | --- | --- |
| `DIM_DATA` | Role-playing | data (`YYYYMMDD`) | Ver decisão 3 |
| `DIM_CLIENTE` | SCD 2 | `id_cliente_unico` | cidade, UF, região, vigência |
| `DIM_VENDEDOR` | Simples (SCD 1) | `id_vendedor` | cidade, UF, região |
| `DIM_FORMA_PARCELA` | Junk | forma + faixa de parcelas | forma de pagamento, faixa de parcelas (1x, 2–3x, 4–6x, 7x ou mais) |

- **`DIM_FORMA_PARCELA` é uma junk:** junta duas informações de baixa cardinalidade, só com as combinações que existem nos dados.
- **`id_pedido` é uma dimensão degenerada:** fica nas duas fatos, sem tabela própria. Serve para ligar as fatos e rastrear o pedido.
- **Grupo de status e flags** (`ds_grupo_pedido`, `fl_aprovado`, `fl_entregue_com_atraso`, `fl_etapa_inconsistente`, `fl_aprovacao_registrada_depois`, `fl_multiplos_vendedores`, `fl_envio_no_prazo`) ficam como **colunas da `FATO_SLA_PEDIDO`**. São poucas, e no Power BI viram filtros direto. Uma junk com essas combinações seria a alternativa, se a quantidade de flags crescer.
- **Vendedor na `FATO_SLA_PEDIDO`:** um pedido pode ter itens de mais de um vendedor. A fato recebe o **vendedor principal** (o do item de maior valor no pedido; desempate pelo menor `id_item`) e a flag `fl_multiplos_vendedores`.
  - Conferência na `stg.itens_pedido`: **1.274 pedidos com mais de um vendedor, de 98.353 com item (1,3%)**. Com tão poucos casos, manter o grão no pedido é melhor que criar uma fato no grão pedido × vendedor, que obrigaria a contar pedidos com `COUNT(DISTINCT)`.
  - **SLA do vendedor:** a flag `fl_envio_no_prazo` diz se o pedido foi entregue à transportadora até o prazo de postagem (`dt_limite_envio`): data de envio ≤ menor prazo entre os itens do pedido. É o prazo que o próprio vendedor tinha, então mede o compromisso dele.
  - Limite: no Olist, a data de envio está no pedido, e não por item. Nos 1,3% de pedidos com mais de um vendedor, o tempo e o prazo são atribuídos ao vendedor principal. A análise de frete e de preço por vendedor fica fora deste modelo (seria uma fato no grão do item).

## Decisão 6: Cliente e região

- **SCD 2 na `DIM_CLIENTE`.**
- **Chave de negócio:** `id_cliente_unico` (a pessoa). O `id_cliente` é "o cliente daquele pedido" e serve para montar as versões.
- **Atributos que geram nova versão:** cidade ou UF.
- **Colunas de controle:** `sk_cliente`, `dt_inicio_vigencia`, `dt_fim_vigencia` e `fl_versao_atual`.
- **Montagem:** as versões saem dos pedidos de cada pessoa, em ordem de data de compra. Uma nova versão começa quando a cidade ou a UF muda.
- **Ligação com as fatos:** cada pedido aponta para a versão vigente na data de compra.
- **Impacto:** 39 pessoas mudaram de UF e 122 de cidade entre pedidos (perfil, bloco 3).
- **Por que não a região direto no pedido:** a região no pedido resolveria o TPV por região, mas perderia a dimensão de cliente como pessoa, que é a base da recompra (2.997 clientes recorrentes). O SCD 2 resolve as duas coisas.

## Decisão 7: Medidas

| Tipo | Significa |
| --- | --- |
| Aditiva | Soma em qualquer dimensão, inclusive no tempo |
| Semiaditiva | Soma em algumas dimensões, mas não no tempo (ex.: saldo) |
| Não aditiva | Não se soma; calcula-se a partir de outras medidas |

### `FATO_PAGAMENTO`

| Medida | Tipo | Como se agrega |
| --- | --- | --- |
| Valor pago (`vl_pagamento`) | Aditiva | `SUM` |
| Linhas de pagamento | Aditiva | `COUNT(*)` |
| Pedidos | Não aditiva | `COUNT(DISTINCT id_pedido)`. Um pedido pago com voucher e cartão conta 1 em cada forma e 1 no total: a soma por forma passa do total |
| Ticket médio por pedido | Não aditiva | `SUM(vl_pagamento) / COUNT(DISTINCT id_pedido)` |
| Parcelas (`qt_parcelas`) | Não aditiva | Média, máximo ou distribuição; somar parcelas de pedidos diferentes não tem sentido |

### `FATO_SLA_PEDIDO`

| Medida | Tipo | Como se agrega |
| --- | --- | --- |
| Pedidos | Aditiva | `COUNT(*)` |
| Dias para aprovação, envio e entrega | Não aditiva no que se reporta | A coluna pode ser somada só como passo para a média. O dashboard mostra a **mediana** (o tempo típico, porque as durações são assimétricas), e a mediana não pode ser somada nem combinada a partir de subtotais |
| Dias de atraso (`nr_dias_previsto_entrega`) | Não aditiva no que se reporta | Mediana e % com atraso |
| Taxa de aprovação | Não aditiva | `SUM(fl_aprovado) / COUNT(*)`: razão de somas, nunca a média de taxas diárias |
| % entregue com atraso | Não aditiva | `SUM(fl_entregue_com_atraso) / COUNT(*)` dos pedidos entregues |
| % postado no prazo | Não aditiva | `SUM(fl_envio_no_prazo) / COUNT(*)` dos pedidos enviados |

## Diagrama

```mermaid
erDiagram
    DIM_DATA ||--o{ FATO_PAGAMENTO : "data de aprovação"
    DIM_FORMA_PARCELA ||--o{ FATO_PAGAMENTO : "forma + faixa de parcelas"
    DIM_CLIENTE ||--o{ FATO_PAGAMENTO : "cliente (versão na data de compra)"
    DIM_DATA ||--o{ FATO_SLA_PEDIDO : "compra, aprovação, envio, entrega, prevista"
    DIM_CLIENTE ||--o{ FATO_SLA_PEDIDO : "cliente (versão na data de compra)"
    DIM_VENDEDOR ||--o{ FATO_SLA_PEDIDO : "vendedor principal"

    FATO_PAGAMENTO {
        string id_pedido "degenerada"
        int nr_sequencial_pagamento
        int sk_data_aprovacao
        int sk_forma_parcela
        int sk_cliente
        int qt_parcelas
        numeric vl_pagamento
    }
    FATO_SLA_PEDIDO {
        string id_pedido "degenerada"
        int sk_data_compra
        int sk_data_aprovacao
        int sk_data_envio
        int sk_data_entrega
        int sk_data_prevista
        int sk_cliente
        int sk_vendedor
        string ds_grupo_pedido
        numeric nr_dias_aprovacao
        numeric nr_dias_envio
        numeric nr_dias_entrega
        int nr_dias_previsto_entrega
        boolean fl_aprovado
        boolean fl_entregue_com_atraso
        boolean fl_etapa_inconsistente
        boolean fl_aprovacao_registrada_depois
        boolean fl_multiplos_vendedores
        boolean fl_envio_no_prazo
    }
    DIM_DATA {
        int sk_data "YYYYMMDD"
        date dt_data
        boolean fl_feriado
        boolean fl_dia_util
    }
    DIM_CLIENTE {
        int sk_cliente
        string id_cliente_unico
        string ds_cidade
        string sg_uf
        string ds_regiao
        date dt_inicio_vigencia
        date dt_fim_vigencia
        boolean fl_versao_atual
    }
    DIM_VENDEDOR {
        int sk_vendedor
        string id_vendedor
        string ds_cidade
        string sg_uf
        string ds_regiao
    }
    DIM_FORMA_PARCELA {
        int sk_forma_parcela
        string ds_forma_pagamento
        string ds_faixa_parcelas
    }
```
