@ -0,0 +1,100 @@
# Dashboard de Operações de Payments

> **Projeto em construção.** Este README é provisório e descreve o que já está pronto (etapas 0 a 3). A versão final, em português e inglês, sai com a publicação do dashboard, prevista para março de 2027.

Painel de operações de pagamentos de um marketplace: volume transacionado, taxa de aprovação, tempo de cada etapa do pedido (SLA), gargalos e, ao final, um teste A/B da taxa de aprovação. O dashboard será feito no **Power BI**, com Power Query, modelo estrela e DAX, sobre um data warehouse em **PostgreSQL** montado a partir de dados públicos.

## Perguntas de negócio

1. Quanto foi transacionado (TPV) e quantos pedidos houve por mês, por forma de pagamento e por região?
2. Qual é a taxa de aprovação dos pagamentos, e o que ela mede de verdade nesta base?
3. Quanto tempo leva cada etapa (compra → aprovação → envio → entrega)? Onde está o gargalo?
4. Que % dos pedidos chega depois da data prevista?
5. *(Próximas etapas)* Quantas pessoas a central de atendimento precisa para cumprir o SLA? Uma mudança no checkout aumentou a aprovação?

## Dados

- **[Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce)** (Kaggle, licença CC BY-NC-SA 4.0). São usadas 5 tabelas: pedidos, pagamentos, itens, clientes e vendedores. Os CSVs não ficam no repositório: veja "Como rodar".
- **Dados sintéticos** *(próximas etapas)*: chamados da central de atendimento e um experimento A/B no checkout, gerados em Python.

O projeto usa **apenas dados públicos ou sintéticos**. Nenhum dado, número ou caso real de empresa é usado, por sigilo e pela LGPD.

## Arquitetura

```
CSV (Olist) → raw (texto, sem transformação) → stg (tipos e regras) → dw (modelo estrela) → Power BI
```

| Camada | O que faz | Status |
| --- | --- | --- |
| `raw` | Guarda os CSVs como chegaram, todas as colunas em texto | Pronta |
| `stg` | Tipos certos, regras do perfil aplicadas, flags e durações; uma tabela por entidade, no grão da origem | Pronta |
| `dw` | Modelo estrela: fatos, dimensões, D_DATA com feriados | Próxima etapa |

## Estrutura do repositório

```
├── docs/
│   └── perfil.md                  # achados do perfil e decisões sobre os dados
├── notebooks/
│   └── 02_perfil_estatistico.ipynb
├── sql/
│   ├── 00_ddl_raw.sql             # schema e tabelas raw
│   ├── 01_perfil.sql              # perfil dos dados (só leitura)
│   ├── 02_base_estatistica.sql    # base do notebook estatístico
│   └── 03_staging.sql             # schema stg e conferências
├── src/
│   └── carregar_dados.py          # carga dos CSVs na camada raw
├── .env.example
└── requirements.txt
```

## Como rodar

1. **Pré-requisitos:** Python 3.10+ e PostgreSQL. Instale as dependências:
   ```bash
   pip install -r requirements.txt
   ```
2. **Banco:** crie um banco vazio no PostgreSQL e copie o `.env.example` para `.env`, preenchendo `PG_USER`, `PG_PASSWORD`, `PG_HOST`, `PG_PORT` e `PG_DB`.
3. **Dados:** baixe o dataset do Kaggle e coloque estes 5 arquivos em `dados/olist/`:
   `olist_orders_dataset.csv`, `olist_order_payments_dataset.csv`, `olist_order_items_dataset.csv`, `olist_customers_dataset.csv` e `olist_sellers_dataset.csv`.
4. **Carga da raw:** o script cria o schema `raw`, carrega os CSVs e confere as contagens (arquivo x pandas x banco):
   ```bash
   python src/carregar_dados.py
   ```
5. **Staging:** rode o `sql/03_staging.sql` no banco (pelo pgAdmin, DBeaver ou `psql`). As conferências estão no fim do arquivo.
6. **Análises (opcional):** o `sql/01_perfil.sql` traz o perfil dos dados, e o notebook `notebooks/02_perfil_estatistico.ipynb`, o perfil estatístico.

## Andamento

| Etapa | Entrega | Status |
| --- | --- | --- |
| 0 | Repositório, carga da raw com conferência de contagens | Concluída |
| 1 | Perfil dos dados em SQL (45 consultas) e decisões em `docs/perfil.md` | Concluída |
| 2 | Perfil estatístico em Python (IQR, MAD, Kruskal-Wallis, qui-quadrado, Spearman) | Concluída |
| 3 | Staging com as regras do perfil | Concluída |
| 4 | Desenho do modelo estrela | Próxima |
| 5 a 7 | D_DATA com feriados, DW, Power Query, modelo e DAX | Jan/2027 |
| 8 e 9 | Fila da central de atendimento e dashboard | Fev/2027 |
| 10 e 11 | Teste A/B da taxa de aprovação, README final e publicação | Mar/2027 |

## Principais achados até agora

Período de análise: janeiro de 2017 a agosto de 2018 (99.092 pedidos).

- **O boleto é o gargalo da aprovação:** mediana de 29 h até a aprovação, contra 0,3 h no cartão. Com cerca de 20% dos pedidos, ele responde por cerca de 64% do tempo médio de aprovação.
- **Taxa de aprovação de 99,88%,** mas ela mede a confirmação do pagamento do pedido (cartão autorizado, boleto pago), e não a autorização de transações: a base não registra tentativas recusadas.
- **Juros do parcelamento:** no cartão parcelado, o valor pago pode superar preço + frete. A % de pedidos com diferença sobe de 0,03% em 1x para cerca de 1% em 7x a 10x.
- **Valor do pedido muito assimétrico:** mediana de R$ 105,28 e média de R$ 160,22. Os 7,9% de pedidos acima de R$ 348,79 somam 34% do valor, e são compras legítimas.
- **Diferenças pequenas na prática:** o valor muda pouco por forma de pagamento (ε² = 0,009) e por região (ε² = 0,013). Com cerca de 98 mil pedidos, quase tudo dá p < 0,001, então o projeto sempre reporta o tamanho do efeito.
- **Entrega:** 6,77% dos pedidos entregues chegaram depois da data prevista, que é folgada (o pedido típico chega 12 dias antes).

Os números, as decisões sobre os dados e os limites de cada métrica estão em [`docs/perfil.md`](docs/perfil.md).

## Tecnologias

PostgreSQL · SQL (CTEs, window functions) · Python (pandas, SciPy, statsmodels, scikit-posthocs, SQLAlchemy) · Power BI *(próximas etapas)* · Git

## Autor

Pedro Freixo · [GitHub](https://github.com/freixopedro23)
