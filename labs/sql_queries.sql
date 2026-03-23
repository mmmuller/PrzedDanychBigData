-- =============================================================================
-- Exercise 3 — Glue Data Catalog + Athena SQL Queries
-- Database : datalake_raw_640842518715_mm_s1203152
-- Table    : crawler_stockdata  (created by Glue Crawler gc-raw-...)
-- Workgroup: development
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 3b. Highest BUY / SELL order values in hourly buckets per symbol
--     Sorted from oldest to newest hourly bucket.
--     transaction_ts is a Unix epoch timestamp (seconds).
-- -----------------------------------------------------------------------------
SELECT
    symbol,
    type,
    date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H') AS HourlyBucket,
    MAX(price)         AS max_price,
    MAX(amount)        AS max_amount,
    MAX(dollar_amount) AS max_dollar_amount
FROM "datalake_raw_640842518715_mm_s1203152"."crawler_stockdata"
GROUP BY
    symbol,
    type,
    date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H')
ORDER BY HourlyBucket ASC;


-- -----------------------------------------------------------------------------
-- 3c. Compare HourlyBucket (from producer timestamp) with S3 partition columns
--     (from Firehose arrival time).
--
--     Observation: HourlyBucket values (2020-10-01T00, 2020-10-01T01, ...)
--     do NOT match the partition columns year/month/day/hour which reflect
--     the time data arrived in the Kinesis pipeline (i.e. current wall-clock
--     time). This is the fundamental RAW zone partitioning problem addressed
--     in Exercise 4 where Lambda re-partitions data by transaction_ts.
-- -----------------------------------------------------------------------------
SELECT
    symbol,
    type,
    date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H')   AS HourlyBucket,
    concat(
        cast(year  AS varchar), '-',
        lpad(cast(month AS varchar), 2, '0'), '-',
        lpad(cast(day   AS varchar), 2, '0'), 'T',
        lpad(cast(hour  AS varchar), 2, '0')
    )                                                            AS PartitionBucket,
    MAX(price)         AS max_price,
    MAX(amount)        AS max_amount,
    MAX(dollar_amount) AS max_dollar_amount
FROM "datalake_raw_640842518715_mm_s1203152"."crawler_stockdata"
GROUP BY
    symbol,
    type,
    date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H'),
    year, month, day, hour
ORDER BY HourlyBucket ASC;


-- =============================================================================
-- Exercise 4 — PROCESSED zone queries
-- Database : datalake_processed_640842518715_mm_s1203152
-- Table    : processed_stockdata  (Parquet / Snappy, partitioned by symbol + transaction_ts)
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 4a. Register / refresh partitions after Lambda writes new Parquet files
-- -----------------------------------------------------------------------------
MSCK REPAIR TABLE "datalake_processed_640842518715_mm_s1203152"."processed_stockdata";


-- -----------------------------------------------------------------------------
-- 4.5b. Reconciliation — compare record counts between RAW and PROCESSED zones
--       for BTC_USD, first hourly bucket (2020-10-01T00).
--       Expected result: both queries return the same count (337 records).
-- -----------------------------------------------------------------------------

-- RAW zone — filter by producer timestamp (transaction_ts)
SELECT count(*) AS raw_count
FROM "datalake_raw_640842518715_mm_s1203152"."crawler_stockdata"
WHERE symbol = 'BTC_USD'
  AND date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H') = '2020-10-01T00';

-- PROCESSED zone — filter by partition columns (derived from transaction_ts by Lambda ETL)
SELECT count(*) AS processed_count
FROM "datalake_processed_640842518715_mm_s1203152"."processed_stockdata"
WHERE symbol = 'BTC_USD'
  AND year = 2020 AND month = 10 AND day = 1 AND hour = 0;
