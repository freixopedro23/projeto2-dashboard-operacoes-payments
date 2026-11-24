"""Carga dos CSVs do Olist nas tabelas raw_* do PostgreSQL (etapa 0)."""
import csv
import os
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import create_engine, text

ROOT = Path(__file__).resolve().parent.parent
DDL = ROOT / "sql" / "00_ddl_raw.sql"
ARQUIVOS_PATH = ROOT / "dados" / "olist"
SCHEMA = "raw"

# tabela raw -> arquivo CSV
ARQUIVOS = {
    "raw_order_payments": "olist_order_payments_dataset.csv",
    "raw_orders": "olist_orders_dataset.csv",
    "raw_customers": "olist_customers_dataset.csv",
    "raw_order_items": "olist_order_items_dataset.csv",
    "raw_sellers": "olist_sellers_dataset.csv",
}


def criar_engine():
    """Cria a conexão com o banco de dados PostgreSQL."""
    load_dotenv(ROOT / ".env")
    url = (
        f"postgresql+psycopg2://{os.getenv('PG_USER')}:{os.getenv('PG_PASSWORD')}"
        f"@{os.getenv('PG_HOST', 'localhost')}:{os.getenv('PG_PORT', '5432')}"
        f"/{os.getenv('PG_DB')}"
    )
    return create_engine(url)


def conferir_arquivos():
    """Para o script antes de mexer no banco se faltar algum CSV (fail fast)."""
    faltando = [arq for arq in ARQUIVOS.values() if not (ARQUIVOS_PATH / arq).exists()]
    if faltando:
        raise FileNotFoundError(
            f"Faltam {len(faltando)} arquivo(s) em {ARQUIVOS_PATH}: {', '.join(faltando)}. "
            "Nenhuma tabela foi apagada."
        )


def recriar_tabelas(engine):
    """Roda o DDL: cria o schema e apaga e recria as tabelas raw, para a carga não duplicar."""
    with engine.begin() as conn:
        conn.exec_driver_sql(DDL.read_text(encoding="utf-8"))


def contar_registros_arquivo(caminho):
    """Conta os registros do CSV sem o pandas (caminho independente para a conferência).

    O módulo csv respeita as aspas, então um campo com quebra de linha conta como
    um registro só. O cabeçalho é descontado.
    """
    with open(caminho, newline="", encoding="utf-8") as f:
        leitor = csv.reader(f)
        next(leitor)
        return sum(1 for _ in leitor)


def carregar_tabela(engine, tabela, arquivo):
    """Carrega o CSV na tabela raw correspondente e devolve quantas linhas o pandas leu."""
    # Raw guarda o dado como chegou: só o campo vazio vira NULL.
    # Textos como "NA", "null" ou "None" ficam como texto (keep_default_na=False).
    df = pd.read_csv(
        ARQUIVOS_PATH / arquivo,
        dtype=str,
        keep_default_na=False,
        na_values=[""],
    )
    df.to_sql(tabela, engine, schema=SCHEMA, if_exists="append", index=False,
              method="multi", chunksize=1000)
    return len(df)


def conferir_contagens(engine, contagens):
    """Compara arquivo (módulo csv) x pandas x banco para cada tabela."""
    print(f"{'tabela':<22} {'arquivo':>9} {'pandas':>9} {'banco':>9}  status")
    tudo_ok = True
    with engine.connect() as conn:
        for tabela, (n_arquivo, n_pandas) in contagens.items():
            n_banco = conn.execute(text(f"SELECT COUNT(*) FROM {SCHEMA}.{tabela}")).scalar()
            ok = n_arquivo == n_pandas == n_banco
            tudo_ok = tudo_ok and ok
            print(f"{tabela:<22} {n_arquivo:>9,} {n_pandas:>9,} {n_banco:>9,}  "
                  f"{'OK' if ok else 'DIVERGENTE'}")
    return tudo_ok


def main():
    conferir_arquivos()
    engine = criar_engine()
    recriar_tabelas(engine)
    contagens = {}
    for tabela, arquivo in ARQUIVOS.items():
        n_arquivo = contar_registros_arquivo(ARQUIVOS_PATH / arquivo)
        n_pandas = carregar_tabela(engine, tabela, arquivo)
        contagens[tabela] = (n_arquivo, n_pandas)
    if not conferir_contagens(engine, contagens):
        raise SystemExit("Contagens divergentes: confira a leitura dos arquivos.")


if __name__ == "__main__":
    main()