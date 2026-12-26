"""Glue job: bronze raw JSON -> silver hourly Parquet.

Each bronze object holds one city-day as returned by Open-Meteo, with the
hourly values in parallel arrays. This job:

1. explodes the arrays into one row per city and hour,
2. drops rows whose values fall outside physical limits,
3. keeps only the most recently ingested copy of each city-hour
   (backfills and retries rewrite days), and
4. overwrites only the observation_date partitions it produced.

The whole bronze prefix is reprocessed every run. That keeps the job simple
and idempotent; at this data volume (a few kB per city-day) it costs nothing.
"""

import argparse

from pyspark.sql import DataFrame, SparkSession, Window
from pyspark.sql import functions as F

# Inclusive limits; rows outside them are treated as sensor or API errors.
LIMITS = {
    "temperature_c": (-90.0, 60.0),
    "relative_humidity_pct": (0.0, 100.0),
    "precipitation_mm": (0.0, 500.0),
    "wind_speed_kmh": (0.0, 500.0),
}


def parse_args(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--source_path", required=True)
    parser.add_argument("--target_path", required=True)
    # Glue adds its own arguments (--JOB_NAME, --TempDir, ...); ignore them.
    args, _ = parser.parse_known_args(argv)
    return args


def flatten(raw: DataFrame) -> DataFrame:
    exploded = raw.select(
        "city",
        "latitude",
        "longitude",
        "ingested_at",
        "response",
        F.posexplode("response.hourly.time").alias("pos", "hour"),
    )
    return exploded.select(
        "city",
        F.col("latitude").cast("double").alias("latitude"),
        F.col("longitude").cast("double").alias("longitude"),
        F.to_timestamp("hour", "yyyy-MM-dd'T'HH:mm").alias("observed_at"),
        F.expr("response.hourly.temperature_2m[pos]").cast("double").alias("temperature_c"),
        F.expr("response.hourly.relative_humidity_2m[pos]").cast("double").alias("relative_humidity_pct"),
        F.expr("response.hourly.precipitation[pos]").cast("double").alias("precipitation_mm"),
        F.expr("response.hourly.wind_speed_10m[pos]").cast("double").alias("wind_speed_kmh"),
        F.to_timestamp("ingested_at").alias("ingested_at"),
    )


def within_limits(hourly: DataFrame) -> DataFrame:
    condition = F.col("observed_at").isNotNull() & F.col("city").isNotNull()
    for column, (low, high) in LIMITS.items():
        # Missing values are allowed (the API returns null for gaps); wrong ones are not.
        condition &= F.col(column).isNull() | F.col(column).between(low, high)
    return hourly.where(condition)


def latest_copy(hourly: DataFrame) -> DataFrame:
    newest_first = Window.partitionBy("city", "observed_at").orderBy(F.col("ingested_at").desc())
    return (
        hourly.withColumn("_rank", F.row_number().over(newest_first))
        .where(F.col("_rank") == 1)
        .drop("_rank")
    )


def transform(raw: DataFrame) -> DataFrame:
    silver = latest_copy(within_limits(flatten(raw)))
    return silver.withColumn("observation_date", F.date_format("observed_at", "yyyy-MM-dd"))


def main():
    args = parse_args()
    spark = (
        SparkSession.builder.appName("bronze_to_silver")
        .config("spark.sql.sources.partitionOverwriteMode", "dynamic")
        .config("spark.sql.session.timeZone", "UTC")
        .getOrCreate()
    )

    # recursiveFileLookup turns off partition discovery, so the dt=/city=
    # folders do not clash with the city field inside each record.
    raw = spark.read.option("recursiveFileLookup", "true").json(args.source_path)
    silver = transform(raw)

    (
        silver.repartition("observation_date")
        .write.mode("overwrite")
        .partitionBy("observation_date")
        .parquet(args.target_path)
    )
    print(f"Wrote {silver.count()} hourly rows to {args.target_path}")


if __name__ == "__main__":
    main()
