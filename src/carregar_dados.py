""" Carga dos CSVs nas tabelas raw_* do PostgreSQL (etapa 0)."""
import os
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import create_engine, text

ROOT = Path(__file__).resolve().parent.parent
DDL = ROOT / "sql" / "00_ddl_raw.sql"
ARQUIVOS_PATH = ROOT / "dados" / "olist"

# arquivos csv
ARQUIVOS = {
    "raw_order_payments": "olist_order_payments_dataset.csv",
    "raw_orders": "olist_orders_dataset.csv",
    "raw_customers": "olist_customers_dataset.csv",
    "raw_order_items": "olist_order_items_dataset.csv",
    "raw_sellers": "olist_sellers_dataset.csv"
}

def criar_engine():
    """ Cria a conexão com o banco de dados PostgreSQL"""
    load_dotenv(ROOT / ".env")
    url = (
        f"postgresql+psycopg2://{os.getenv('PG_USER')}:{os.getenv('PG_PASSWORD')}"
        f"@{os.getenv('PG_HOST', 'localhost')}:{os.getenv('PG_PORT', '5432')}"
        f"/{os.getenv('PG_DB')}"
    )
    return create_engine(url)

def recriar_tabelas(engine):
    """Roda o DDL criado no PostgreSQL. Apaga as tabelas raw para a carga não duplicar"""
    with engine.begin() as conn:
        conn.exec_driver_sql(DDL.read_text(encoding="utf-8"))

def carregar_tabela(engine, tabela, arquivo):
    """Carrega o CSV na tabela raw_* correspondente"""
    df = pd.read_csv(ARQUIVOS_PATH / arquivo, sep=",", dtype=str)
    df.to_sql(tabela, engine, schema="raw", if_exists="append", index=False,
              method="multi", chunksize=1000)
    return len(df)

def conferir_contagens(engine, esperado):
    """Confere se a quantidade de registros no CSV é igual à quantidade de registros no banco"""
    with engine.connect() as conn:
        for tabela, n_csv in esperado.items():
            n_banco = conn.execute(text(f"SELECT COUNT(*) FROM raw.{tabela}")).scalar()
            status = "OK" if n_banco == n_csv else "DIVERGENTE"
            print(f"{tabela:<26} csv={n_csv:>5}  banco={n_banco:>5}  {status}")

def main():
    engine = criar_engine()
    recriar_tabelas(engine)
    esperado = {}
    for tabela, arquivo in ARQUIVOS.items():
        esperado[tabela] = carregar_tabela(engine, tabela, arquivo)
    conferir_contagens(engine, esperado)

if __name__ == "__main__":
    main()