# Cloud Data Processing — Data Lake on AWS
## UAM Labs: Exercises 1–4 Solutions

**Student:** Mikolaj Muller (`mm`, index: `s1203152`)  
**AWS Account:** `640842518715`  
**Region:** `us-east-1`

---

## Project Structure

```
labs/
├── terraform/          # Infrastructure as Code (all exercises)
│   ├── provider.tf     # AWS provider configuration
│   ├── variables.tf    # Variable definitions
│   ├── terraform.tfvars# Variable values (account, initials, index)
│   ├── main.tf         # Local values (common_tags)
│   ├── s3.tf           # Exercise 1 — S3 buckets
│   ├── kinesis_ds.tf   # Exercise 1 — Kinesis Data Stream
│   ├── kinesis_fh.tf   # Exercise 2 — Kinesis Firehose
│   ├── glue_dc.tf      # Exercise 3 — Glue databases, crawlers, table
│   ├── athena.tf       # Exercise 3 — Athena workgroup
│   └── lambda.tf       # Exercise 4 — Lambda ETL + SSM parameter
├── lambda/
│   ├── lambda_definition.py            # Lambda ETL function source
│   ├── lambda_definition.zip           # Packaged Lambda code
│   └── awswrangler-layer-2.7.0-py3.8.zip  # Lambda layer (awswrangler)
└── data_generator/
    └── generator.py    # Crypto stock data generator
```

---

## Prerequisites

```bash
cd labs/terraform/
terraform init
terraform apply
```

---

## Exercise 1 — S3 Buckets + Kinesis Data Stream

### Resources created

| Resource | Name |
|---|---|
| S3 RAW bucket | `datalake-raw-640842518715-mm-s1203152` |
| S3 PROCESSED bucket | `datalake-processed-640842518715-mm-s1203152` |
| Kinesis Data Stream | `cryptostock-640842518715-mm-s1203152` |

### Key parameters

- **S3 buckets**: `force_destroy = true`, tag `Environment = DEV`
- **KDS**: 1 shard, retention 24h (default), `enforce_consumer_deletion = true`
- **KDS shard-level metrics**: `IncomingBytes`, `OutgoingBytes`, `IncomingRecords`, `OutgoingRecords`

### Run the data generator

```bash
cd labs/data_generator/
python generator.py -k cryptostock-640842518715-mm-s1203152
```

For a single run (all historical data at once):

```bash
python generator.py -k cryptostock-640842518715-mm-s1203152 -r
```

---

## Exercise 2 — Kinesis Firehose Delivery Stream

### Resource created

| Resource | Name |
|---|---|
| Kinesis Firehose | `firehose-640842518715-mm-s1203152` |

### Configuration

- **Source**: Kinesis Data Stream `cryptostock-640842518715-mm-s1203152`
- **Destination**: S3 RAW bucket
- **Buffer size**: 1 MB
- **Buffer interval**: 60 seconds
- **IAM Role**: `LabRole`

### S3 prefixes

| Type | Prefix |
|---|---|
| Data | `raw-zone/stockdata/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/hour=!{timestamp:HH}/` |
| Errors | `raw-zone/stockdata_errors/!{firehose:error-output-type}/year=!{timestamp:yyyy}/month=!{timestamp:MM}/day=!{timestamp:dd}/hour=!{timestamp:HH}/` |

> **Note:** Partitioning is based on the **arrival time** in Kinesis Data Stream (`ApproximateArrivalTimestamp`), not the actual transaction time (`transaction_ts`). This mismatch is addressed in Exercise 4.

---

## Exercise 3 — Glue Data Catalog + Athena

### Resources created

| Resource | Name |
|---|---|
| Glue DB (RAW) | `datalake_raw_640842518715_mm_s1203152` |
| Glue DB (PROCESSED) | `datalake_processed_640842518715_mm_s1203152` |
| Glue Crawler (RAW) | `gc-raw-640842518715-mm-s1203152` |
| S3 Athena results bucket | `athena-results-640842518715-mm-s1203152` |
| Athena Workgroup | `development` |

### Glue Crawler — RAW zone

- **S3 path**: `s3://datalake-raw-640842518715-mm-s1203152/raw-zone/stockdata/`
- **Table prefix**: `crawler_` → creates table `crawler_stockdata`
- **IAM Role**: `LabRole`

Run the crawler from AWS Console (Glue → Crawlers → `gc-raw-...` → Run), then verify the table `crawler_stockdata` is created in Glue.

### Athena Workgroup

- **Name**: `development`
- **Results location**: `s3://athena-results-640842518715-mm-s1203152/output/`
- **Results lifecycle**: automatically deleted after **1 day**
- `enforce_workgroup_configuration = true`

### SQL Query — Highest BUY/SELL orders in hourly buckets (Exercise 3b/3c)

```sql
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
```

> **Observation (Exercise 3c):** The `HourlyBucket` column derived from `transaction_ts` (producer timestamp, e.g. `2020-10-01T00`) will not match the S3 partition columns (`year`, `month`, `day`, `hour`) which reflect the **arrival time** in the Kinesis pipeline (current time). This is the fundamental RAW zone partitioning problem solved in Exercise 4.

---

## Exercise 4 — Lambda ETL: RAW → PROCESSED (Parquet + repartitioning)

### Resources created

| Resource | Name |
|---|---|
| Lambda Layer | `aws_wrangler_640842518715_mm_s1203152` |
| Lambda Function | `etl-post-processing-640842518715-mm-s1203152` |
| SSM Parameter | `/datalake/processed_bucket_name` |
| Glue Table (PROCESSED) | `processed_stockdata` in `datalake_processed_...` |
| Glue Crawler (PROCESSED) | `gc-processed-640842518715-mm-s1203152` |

### Lambda function summary

- **Runtime**: Python 3.8
- **Handler**: `lambda_definition.etl_function`
- **Timeout**: 300s | **Memory**: 512 MB
- **Layer**: `awswrangler 2.7.0` (Parquet read/write)
- **Trigger**: S3 `ObjectCreated` on `datalake-raw-.../raw-zone/`
- **IAM Role**: `LabRole`

### Data flow

```
Kinesis Data Stream
       ↓
Kinesis Firehose → s3://datalake-raw-.../raw-zone/stockdata/   (JSON, arrival-time partitions)
                                    ↓  [S3 trigger]
                             Lambda ETL
                                    ↓  reads SSM: /datalake/processed_bucket_name
                                    ↓  re-partitions by transaction_ts
       s3://datalake-processed-.../processed-zone/stockdata/   (Parquet/Snappy, producer-time partitions)
```

### Processed zone S3 structure

```
processed-zone/
└── stockdata/
    └── symbol=BTC_USD/
        └── year=2020/
            └── month=10/
                └── day=1/
                    └── hour=0/
                        └── <filename>.parquet
```

### Exercise 4.6 — Lambda Parameterization with SSM Parameter Store

#### Problem

The original Lambda implementation read the source bucket name directly from the S3 event and wrote the processed output back to **the same bucket** under a different prefix (`processed-zone/`):

```python
# Original (hardcoded to source bucket)
bucket = record["s3"]["bucket"]["name"]   # = datalake-raw-...
dest_prefix = f"s3://{bucket}/processed-zone/stockdata/"
```

This means RAW and PROCESSED data shared the same S3 bucket, which violates the Data Lake zone separation principle. The goal is to store processed data in the dedicated **PROCESSED bucket** (`datalake-processed-...`).

#### Design decision — where to store the destination bucket name?

Several options were considered:

| Option | Pros | Cons |
|---|---|---|
| Hardcode in Lambda code | Simple | Requires code redeploy on any change; secrets in code |
| Lambda environment variable (Terraform) | No code change needed | Value visible in plain text in Lambda config; requires `terraform apply` to change |
| **AWS SSM Parameter Store** | Decoupled from code and infra; changeable at runtime without redeploy; auditable | Requires SSM API call on each invocation |

**SSM Parameter Store** was chosen because it fully decouples the destination from both the Lambda code and the Terraform configuration — the bucket name can be updated at runtime without redeploying the function or re-running `terraform apply`.

#### Implementation

**Step 1 — Terraform: create the SSM parameter** (`lambda.tf`)

```hcl
resource "aws_ssm_parameter" "processed_bucket_name" {
  name  = "/datalake/processed_bucket_name"
  type  = "String"
  value = aws_s3_bucket.processed_bucket.bucket  # resolved at apply time
}
```

The value is automatically set to the PROCESSED bucket name via Terraform reference — no hardcoding.

**Step 2 — Terraform: pass the parameter name to Lambda as an environment variable** (`lambda.tf`)

```hcl
resource "aws_lambda_function" "etl_post_processing" {
  ...
  environment {
    variables = {
      PROCESSED_BUCKET_SSM_PARAM = aws_ssm_parameter.processed_bucket_name.name
    }
  }
}
```

The Lambda receives only the **parameter name** (path), not the value itself. The actual bucket name is fetched at runtime.

**Step 3 — Lambda code: read from SSM at runtime** (`lambda_definition.py`)

```python
import os
import boto3

def get_destination_bucket():
    ssm_param_name = os.environ.get("PROCESSED_BUCKET_SSM_PARAM", "/datalake/processed_bucket_name")
    ssm = boto3.client("ssm")
    response = ssm.get_parameter(Name=ssm_param_name)
    return response["Parameter"]["Value"]

def etl_function(event, context):
    destination_bucket = get_destination_bucket()   # = datalake-processed-640842518715-mm-s1203152
    ...
    dest_prefix = f"s3://{destination_bucket}/processed-zone/stockdata/"
```

#### SSM Parameter details

| Attribute | Value |
|---|---|
| Parameter name | `/datalake/processed_bucket_name` |
| Type | `String` |
| Value | `datalake-processed-640842518715-mm-s1203152` |
| Lambda env var | `PROCESSED_BUCKET_SSM_PARAM` |

---

### Separate Glue Database and Crawler for PROCESSED zone

A dedicated Glue Data Catalog database and crawler were created for the PROCESSED zone in `glue_dc.tf`, keeping it fully separated from the RAW zone catalog.

| Resource | Name |
|---|---|
| Glue DB (PROCESSED) | `datalake_processed_640842518715_mm_s1203152` |
| Glue Crawler (PROCESSED) | `gc-processed-640842518715-mm-s1203152` |
| Glue Table (PROCESSED) | `processed_stockdata` |

The PROCESSED crawler scans:
```
s3://datalake-processed-640842518715-mm-s1203152/processed-zone/
```

Run it after Lambda has written the first Parquet files to the PROCESSED bucket, or use `MSCK REPAIR TABLE` in Athena to register partitions directly.

### Registering the PROCESSED table in Athena (DDL)

Run in Athena (workgroup: `development`) to create the external table pointing to the PROCESSED bucket:

```sql
CREATE EXTERNAL TABLE datalake_processed_640842518715_mm_s1203152.processed_stockdata (
    transaction_date timestamp,
    price            double,
    amount           double,
    dollar_amount    double,
    type             string,
    trans_id         bigint
)
PARTITIONED BY (
    symbol string,
    year   integer,
    month  integer,
    day    integer,
    hour   integer
)
ROW FORMAT SERDE 'org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe'
STORED AS INPUTFORMAT  'org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat'
           OUTPUTFORMAT 'org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat'
LOCATION 's3://datalake-processed-640842518715-mm-s1203152/processed-zone/stockdata/';
```

After creating the table, register all partitions discovered on S3:

```sql
MSCK REPAIR TABLE processed_stockdata;
```

### SQL Query — Reconciliation: RAW vs PROCESSED (Exercise 4.5b)

Run both queries and verify the counts are equal (expected: **337 records** for `BTC_USD` in the first hour `2020-10-01T00`).

```sql
-- RAW zone: filter by producer timestamp
SELECT count(*)
FROM "datalake_raw_640842518715_mm_s1203152"."crawler_stockdata"
WHERE symbol = 'BTC_USD'
  AND date_format(from_unixtime(transaction_ts), '%Y-%m-%dT%H') = '2020-10-01T00';
```

```sql
-- PROCESSED zone: filter by partition columns (derived from transaction_ts by Lambda)
SELECT count(*)
FROM "datalake_processed_640842518715_mm_s1203152"."processed_stockdata"
WHERE symbol = 'BTC_USD'
  AND year = 2020 AND month = 10 AND day = 1 AND hour = 0;
```

> **Expected result:** Both queries return the same count. If they differ, not all data has been generated (restart the generator with `-r` flag and wait for at least 600 records to be flushed to S3).

---

## Terraform Commands Reference

```bash
# Deploy all infrastructure
terraform apply

# Preview changes without applying
terraform plan

# Destroy all resources (run when done with lab)
terraform destroy

# Rebuild Lambda zip after code changes
cd labs/lambda/
zip -j lambda_definition.zip lambda_definition.py
cd ../terraform/
terraform apply   # updates Lambda with new code hash
```

---

## Teardown

```bash
# Stop the data generator (Ctrl+C), then:
cd labs/terraform/
terraform destroy
```

Verify in AWS Console that all S3 buckets are removed. If a bucket was not deleted, it may still contain objects — empty it manually in the console, then delete.
