"""Glue job: silver hourly Parquet -> gold monthly climate (Iceberg, MERGE).

Aggregates the silver hours to one row per city and month and upserts them
into the Iceberg table that Terraform created in the gold database. A MERGE
means re-running is safe and the current month is simply updated each day.
"""

import argparse

from pyspark.sql import DataFrame, SparkSession
from pyspark.sql import functions as F

CATALOG = "glue_catalog"


def parse_args(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--source_path", required=True)
    parser.add_argument("--warehouse_path", required=True)
    parser.add_argument("--gold_database", required=True)
    parser.add_argument("--gold_table", required=True)
    args, _ = parser.parse_known_args(argv)
    return args


def monthly_climate(silver: DataFrame) -> DataFrame:
    return (
        silver.groupBy("city", F.trunc(F.to_date("observed_at"), "month").alias("month"))
        .agg(
            F.avg("temperature_c").alias("avg_temperature_c"),
            F.min("temperature_c").alias("min_temperature_c"),
            F.max("temperature_c").alias("max_temperature_c"),
            F.sum("precipitation_mm").alias("total_precipitation_mm"),
            F.avg("relative_humidity_pct").alias("avg_relative_humidity_pct"),
            F.max("wind_speed_kmh").alias("max_wind_speed_kmh"),
            F.count("*").alias("hours_observed"),
        )
        .withColumn("updated_at", F.current_timestamp())
    )


def merge_statement(database: str, table: str) -> str:
    return f"""
        MERGE INTO {CATALOG}.{database}.{table} AS target
        USING monthly_updates AS source
          ON target.city = source.city AND target.month = source.month
        WHEN MATCHED THEN UPDATE SET *
        WHEN NOT MATCHED THEN INSERT *
    """


def main():
    args = parse_args()
    spark = (
        SparkSession.builder.appName("silver_to_gold")
        .config("spark.sql.extensions", "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions")
        .config(f"spark.sql.catalog.{CATALOG}", "org.apache.iceberg.spark.SparkCatalog")
        .config(f"spark.sql.catalog.{CATALOG}.catalog-impl", "org.apache.iceberg.aws.glue.GlueCatalog")
        .config(f"spark.sql.catalog.{CATALOG}.io-impl", "org.apache.iceberg.aws.s3.S3FileIO")
        .config(f"spark.sql.catalog.{CATALOG}.warehouse", args.warehouse_path)
        .config("spark.sql.session.timeZone", "UTC")
        .getOrCreate()
    )

    silver = spark.read.parquet(args.source_path)
    monthly_climate(silver).createOrReplaceTempView("monthly_updates")
    spark.sql(merge_statement(args.gold_database, args.gold_table))

    rows = spark.table(f"{CATALOG}.{args.gold_database}.{args.gold_table}").count()
    print(f"{args.gold_database}.{args.gold_table} now holds {rows} city-months")


if __name__ == "__main__":
    main()
