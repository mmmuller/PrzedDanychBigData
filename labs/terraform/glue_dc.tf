# Glue Databases
resource "aws_glue_catalog_database" "datalake_db_raw_zone" {
  name = "datalake_raw_${var.account_number}_${var.student_initials}_${var.student_index_no}"
  
  description = "Raw zone database for crypto trading data lake"
}

resource "aws_glue_catalog_database" "datalake_db_processed_zone" {
  name = "datalake_processed_${var.account_number}_${var.student_initials}_${var.student_index_no}"
  
  description = "Processed zone database (Parquet) for crypto trading data lake"
}

# RAW Crawler
resource "aws_glue_crawler" "glue_crawler_raw_zone" {
  database_name = aws_glue_catalog_database.datalake_db_raw_zone.name
  name          = "gc-raw-${var.account_number}-${var.student_initials}-${var.student_index_no}"
  role          = var.lab_role_arn
  table_prefix  = "crawler_"

  s3_target {
    path = "s3://${aws_s3_bucket.raw_bucket.bucket}/raw-zone/stockdata/"
  }

  tags = merge(local.common_tags, {})

  depends_on = [aws_kinesis_firehose_delivery_stream.stock_delivery_stream]
}

# PROCESSED Table
resource "aws_glue_catalog_table" "processed_stockdata" {
  name          = "processed_stockdata"
  database_name = aws_glue_catalog_database.datalake_db_processed_zone.name
  
  table_type = "EXTERNAL_TABLE"
  
  parameters = {
    "parquet.compression" = "SNAPPY"
  }
  
  storage_descriptor {
    location = "s3://${aws_s3_bucket.processed_bucket.bucket}/processed-zone/stockdata/"
    
    input_format  = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetInputFormat"
    output_format = "org.apache.hadoop.hive.ql.io.parquet.MapredParquetOutputFormat"
    
    ser_de_info {
      serialization_library = "org.apache.hadoop.hive.ql.io.parquet.serde.ParquetHiveSerDe"
      parameters = {
        "serialization.format" = "1"
      }
    }
    
    columns {
      name = "transaction_date"
      type = "timestamp"
    }
    
    columns {
      name = "price"
      type = "double"
    }
    
    columns {
      name = "amount"
      type = "double"
    }
    
    columns {
      name = "dollar_amount"
      type = "double"
    }
    
    columns {
      name = "type"
      type = "string"
    }
    
    columns {
      name = "trans_id"
      type = "bigint"
    }
  }
  
  partition_keys {
    name = "symbol"
    type = "string"
  }
  
  partition_keys {
    name = "year"
    type = "int"
  }
  
  partition_keys {
    name = "month"
    type = "int"
  }
  
  partition_keys {
    name = "day"
    type = "int"
  }
  
  partition_keys {
    name = "hour"
    type = "int"
  }
}

# PROCESSED Crawler
resource "aws_glue_crawler" "glue_crawler_processed" {
  database_name = aws_glue_catalog_database.datalake_db_processed_zone.name
  name          = "gc-processed-${var.account_number}-${var.student_initials}-${var.student_index_no}"
  role          = var.lab_role_arn
  
  s3_target {
    path = "s3://${aws_s3_bucket.processed_bucket.bucket}/processed-zone/"
  }
  
  configuration = jsonencode({
    Version = 1.0
    Grouping = {
      TableGroupingPolicy = "CombineCompatibleSchemas"
    }
  })
  
  depends_on = [aws_glue_catalog_table.processed_stockdata]
}

