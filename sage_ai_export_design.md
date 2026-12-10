# Sage AI Data Export Pipeline — Summary & Technical Design

## Purpose

This Snowflake pipeline exports incremental Intacct ERP data for the Cash Forecasting (`cf`) feature to S3 as Parquet. It uses Snowflake streams for change capture, tracking tables for retryable export state, per-pod JSON manifests for coordination, and a final `.done` object to signal that all pods have completed an iteration.

The SQL also contains an initial/backfill export path and an optional notification wrapper that publishes run details to Confluence and Slack.

## At a Glance

| Question | Current behavior |
|---|---|
| What starts a sync? | An external task calls `cf_run_pipeline_with_notification()`. Snowflake tasks for stream consumption and export are defined but intentionally not resumed by this script. |
| Which companies are included? | Incremental CDC includes companies with `ICRW_SCHEMA.companypref.property = 'ENABLECASHFLOW'` and `value = 'T'`. |
| Which records are included? | Inserts and updates whose creation timestamp is on or after the start of the year two years before the current year; the modified timestamp is used only when creation is null. Deletes have no date cutoff, and `company` records have no date cutoff. |
| Where does data go? | Each pod uses its configured `sage_ai_export_stage`. Destinations include US development, pre-production, and production buckets plus regional AU, EU, and CA production buckets. Data is written below `cash_forecasting/incoming/<company>/`. |
| How is completion signaled? | Each pod writes a JSON manifest. Once the expected number of pod manifests exists for an iteration, a `.done` object is written. |

## Architecture Overview

```text
ICRW_SCHEMA source tables
  -> feature-enabled views (joined to companypref)
    -> Snowflake streams
      -> cf_upsert_records / cf_delete_records
        -> configured API views and COPY INTO S3
          -> per-pod JSON manifest
            -> cross-pod .done object
```

For each run, the pipeline works as follows:

1. Feature-enabled views limit the physical Intacct tables to opted-in companies.
2. Snowflake streams record inserts, updates, and deletes against those views.
3. The stream consumer converts change metadata into durable upsert/delete tracking rows. This consumes the stream offsets.
4. The exporter divides pending tracking rows by logical API view and company.
5. For upserts, it reads the current complete record from the logical API view. For deletes, it writes the key and deletion timestamp from the tracking table.
6. `COPY INTO` writes Parquet data to the company's S3 prefix and records success or failure in Snowflake.
7. The pod writes a JSON manifest describing its attempted files.
8. When all expected pods have written the same iteration, a `.done` object signals downstream consumers that the batch is ready.
9. The notification wrapper publishes the run result and debug information to Confluence, then sends a Slack summary.

This separation between CDC keys and API views is intentional: streams determine *which records changed*, while API views determine *the exported schema and current payload*.

## Configuration

The implementation is metadata-driven through four tables:

| Table | Purpose |
|---|---|
| `conf_pod` | Active pod, region, Snowflake stage name, and expected pod count for the region |
| `conf_feature` | Feature-level S3 path, export subdirectory, and manifest prefix |
| `conf_streams` | Physical source tables, optional record/module columns and filters, and the source creation-date column |
| `conf_api_views` | Logical export view names, their source table, and optional `recordtype`/`module` filters |

The production migration is split into one common file and one pod-specific file:

- `migrate.20260916.sage_ai_export_common.sql` creates the shared pipeline objects and feature/object configuration.
- `migrate.20260916.sage_ai_export_p03.sql` through `migrate.20260916.sage_ai_export_p105.sql` configure the region-specific storage integration, stage, and single active pod row. The pod file truncates `conf_pod` before inserting its local pod.

The standalone `sage_ai_export.sql` contains the same core implementation plus a development stage and a sample `p308`/US pod. It should not be used as the source of production destination configuration.

### Current Feature Configuration (`conf_feature`)

| feature | description | s3_feature_path | s3_export_path | manifest_file_prefix |
|---|---|---|---|---|
| `cf` | Cash Forecasting | `cash_forecasting` | `incoming` | `cashflow_data` |

### Current Stream Configuration (`conf_streams`)

| source table | tracked discriminator | source filter | creation-time column |
|---|---|---|---|
| `prrecord` | `recordtype` | `pp`, `pi`, `rp`, `rr`, `ro`, `ri` | `auwhencreated` |
| `prentry` | `recordtype` | `pp`, `pi`, `rp`, `rr`, `ro`, `ri` | `whencreated` |
| `customer` | — | — | `whencreated` |
| `vendor` | — | — | `whencreated` |
| `term` | `modulekey` stored as `module` | `modulekey IS NOT NULL` | `whencreated` |
| `company` | — | — | None; no time filter |
| `location` | — | — | `whencreated` |
| `pymtdetail` | `modulekey` stored as `module` | — | `whencreated` |

### Current Object Configuration (`conf_api_views`)

| Area | Export object | Physical source | Object filter |
|---|---|---|---|
| AR | `accounts_receivable_invoice` | `prrecord` | `recordtype = 'ri'` |
| AR | `accounts_receivable_invoice_line` | `prentry` | `recordtype = 'ri'` |
| AR | `accounts_receivable_payment` | `prrecord` | `recordtype IN ('rp', 'rr', 'ro')` |
| AR | `accounts_receivable_payment_line` | `prentry` | `recordtype IN ('rp', 'rr', 'ro')` |
| AR | `accounts_receivable_payment_detail` | `pymtdetail` | `module = '4.AR'` |
| AR | `accounts_receivable_customer` | `customer` | — |
| AR | `accounts_receivable_term` | `term` | `module = '4.AR'` |
| AP | `accounts_payable_bill` | `prrecord` | `recordtype = 'pi'` |
| AP | `accounts_payable_bill_line` | `prentry` | `recordtype = 'pi'` |
| AP | `accounts_payable_payment` | `prrecord` | `recordtype = 'pp'` |
| AP | `accounts_payable_payment_line` | `prentry` | `recordtype = 'pp'` |
| AP | `accounts_payable_payment_detail` | `pymtdetail` | `module = '3.AP'` |
| AP | `accounts_payable_vendor` | `vendor` | — |
| AP | `accounts_payable_term` | `term` | `module = '3.AP'` |
| Company | `company_config_company_preference` | `company` | — |
| Company | `company_config_location` | `location` | — |

The eight stream sources support sixteen logical export objects. `recordtype` separates documents within the shared `prrecord`/`prentry` tables, while `module` separates AP (`3.AP`) from AR (`4.AR`) for terms and payment details.

## Which Companies Are Synchronized?

Incremental synchronization is controlled by `ICRW_SCHEMA.companypref`. A company is in scope only when it has this preference:

```sql
property = 'ENABLECASHFLOW'
value = 'T'
```

`create_views_and_streams` applies this rule with an inner join, so source rows for other companies do not enter the feature-enabled views or their streams. The normal join key is the source row's `cny_`; the `company` source uses `company.record_ = companypref.cny_`.

To inspect the currently enabled company IDs:

```sql
SELECT DISTINCT cny_
FROM ICRW_SCHEMA.companypref
WHERE property = 'ENABLECASHFLOW'
  AND value = 'T'
ORDER BY cny_;
```

Important: `initial_export` does not independently join to `companypref`. When using it for a controlled backfill, pass the enabled company IDs in `p_cnys`. If `p_cnys` is null or empty, the procedure discovers companies from each API view and may export companies that are not Cash Forecasting-enabled unless those API views apply their own restriction.

## Which Records Are Synchronized?

The time rule is a calendar-year cutoff, not a rolling 24-month window:

```sql
DATE_TRUNC('year', DATEADD(year, -2, CURRENT_DATE()))
```

For example, every run during 2026 uses a cutoff of January 1, 2024.

| Flow | Time behavior |
|---|---|
| Incremental insert/update | For a configured source date column, includes the stream row when `COALESCE(<source creation column>, whenmodified) >= cutoff`. Because this is `COALESCE`, `whenmodified` is used only when the creation timestamp is null; modifying an older record does not normally bring it into scope. |
| Incremental delete | No time filter. A real delete is exported regardless of the deleted row's age, subject to the delete de-duplication rule described below. |
| `company` changes | No time filter because `company` has no configured `whencreated_column`. |
| Initial/backfill export | For dated objects, filters API-view rows by `COALESCE(audit_createddatetime, audit_modifieddatetime) >= cutoff`. Objects without a configured source date column are not time-filtered. |

The current source creation-column mappings are:

| Source | Creation column |
|---|---|
| `prrecord` | `auwhencreated` |
| `prentry`, `customer`, `vendor`, `term`, `location`, `pymtdetail` | `whencreated` |
| `company` | None; no time filter |

Record/module filters further divide shared physical tables into logical objects. For example, AP bills are `prrecord.recordtype = 'pi'`, AP payments are `recordtype = 'pp'`, and AP payment details use `pymtdetail.module = '3.AP'`.

## Feature-Enabled Views and Streams

`create_views_and_streams(p_feature, p_tablename)` creates or replaces `cf_enabled_<table>` views and `cf_enabled_st_<table>` streams. Passing a table name limits recreation to that table; omitting it processes every table configured for the feature.

Each enabled view joins its source table to `ICRW_SCHEMA.companypref`, requiring `property = 'ENABLECASHFLOW'` and `value = 'T'`. Most source tables join `cny_` to `companypref.cny_`; the `company` table uses `record_` because its record key is the company identifier.

Recreating a view/stream can affect unconsumed stream state. The implementation currently calls `create_views_and_streams('cf')` during setup and includes a reminder to process streams before recreation.

## Stream Consumption

`process_stream_changes(p_feature)` consumes every configured stream into feature-specific tracking tables:

- Stream `INSERT` rows become upserts. `METADATA$ISUPDATE` distinguishes operation type `U` from `I`.
- Stream `DELETE` rows are captured only when `METADATA$ISUPDATE = FALSE`, so the delete half of an update is ignored.
- For tables with a configured creation-date column, upserts are limited to records where `COALESCE(<creation column>, whenmodified)` is on or after the start of the year two years before the current year. `company` has no creation-date filter.
- Source-specific filters restrict `prrecord`/`prentry` record types and require a non-null module for `term`.

Delete capture also suppresses a delete when the same key still exists in the source and has a pending original insert. A delete is retained when no matching pending insert exists, or when the source row no longer exists. For `company`, `record_` is stored as both the company identifier and record key.

Each source table is processed in its own transaction. A table-level error rolls back only that table and is included in the procedure result; processing then continues with the remaining tables.

## How to Add an Object to Cash Forecasting

An "object" has two layers in this pipeline:

1. A physical Intacct source table whose changes are captured once in `conf_streams`.
2. One or more logical API views in `conf_api_views`. Multiple logical objects can share a physical table and be separated by `recordtype` or `module`.

AP bills and AP payments are a good example: both use `prrecord`, but their logical views use different `recordtype` filters.

### Case 1: Add a Logical AP Object from an Existing Source Table

Use this path when the physical table is already in `conf_streams`, such as a new `prrecord`-based AP document type.

1. Create the logical Snowflake API view. The incremental exporter requires it to expose:

   - `cnyNumber`: company ID
   - `key`: source `record_`
   - The complete payload to be written to Parquet
   - `audit_createddatetime` and `audit_modifieddatetime` if it will use dated initial exports

2. Check the source-level filter in `conf_streams`. For `prrecord` and `prentry`, the new record type must be included in `extra_filter_to_records`; otherwise the stream consumer will discard it.

3. Add the logical mapping to `conf_api_views`. For example:

```sql
INSERT INTO conf_api_views (feature, viewname, tablename, extra_filter)
VALUES (
    'cf',
    'accounts_payable_<new_object>',
    'prrecord',
    'recordtype = ''<new_record_type>'''
);
```

4. Confirm that every column referenced by `extra_filter` is present in the tracking tables. The current implementation tracks `recordtype` and `module`. A new discriminator requires tracking-table and stream-consumer changes before it can be used.

5. Run a controlled initial export for historical data. Configuration changes affect future stream consumption and do not recover changes that an earlier filter discarded.

6. Validate the API view, tracking rows, Parquet output, `export_data_files`, and pod manifest in a non-production environment before rollout.

Adding only a logical view does not require a new stream because the existing physical table stream is shared.

### Case 2: Add an Object from a New Physical Source Table

Use this path when the source table is not already tracked.

1. Verify that the source table has `record_` and a company key. The generic code expects the company key to be `cny_`; only the `company` table has a hard-coded exception that uses `record_`.

2. Add a `conf_streams` row:

```sql
INSERT INTO conf_streams (
    feature,
    tablename,
    extra_source_columns,
    extra_target_columns,
    extra_filter_to_records,
    whencreated_column
)
VALUES (
    'cf',
    '<physical_table>',
    NULL,
    NULL,
    NULL,
    'whencreated'
);
```

Set `whencreated_column` to the real creation timestamp column. Set it to null only when all inserts/updates should be eligible regardless of age. Use `extra_source_columns`/`extra_target_columns` only for discriminator columns that exist in the feature tracking tables.

3. Create the logical API view and add its `conf_api_views` mapping as described above.

4. Create the enabled view and stream for just the new table:

```sql
CALL create_views_and_streams('cf', '<physical_table>');
```

5. Run a controlled initial export if historical rows are required, then verify an insert, update, and delete end to end.

Do not recreate existing streams casually. Process pending changes first because replacing a view or stream can lose its unconsumed CDC position.

### Updating Existing Configuration

The seed `MERGE` statements in `sage_ai_export.sql` only insert rows when they do not already exist. They do not update existing configuration. Use an explicit `UPDATE`, or extend the `MERGE` with a `WHEN MATCHED THEN UPDATE`, when changing filters or date-column mappings already deployed.

## How to Add a Brand-New Feature

The core procedures accept a feature code, but a new feature is not configuration-only. Use this checklist:

1. Choose a short feature code and add `conf_feature`. Give it a unique S3 feature path and manifest prefix so its files cannot collide with Cash Forecasting files.

```sql
INSERT INTO conf_feature (
    feature,
    description,
    s3_feature_path,
    s3_export_path,
    manifest_file_prefix
)
VALUES (
    '<feature_code>',
    '<description>',
    '<feature_s3_path>',
    'incoming',
    '<manifest_prefix>'
);
```

2. Add the feature's physical sources to `conf_streams` and its logical API views to `conf_api_views`.

3. Create feature-specific tracking tables named exactly `<feature_code>_upsert_records` and `<feature_code>_delete_records`. They must retain the columns used by `process_stream_changes` and `export_data`, including `cny_`, `record_`, `tablename`, `stream_ts`, `data_file_id`, and `operation_type` on the upsert table. Add any discriminator columns referenced by configuration filters.

4. Decide how companies opt in. `create_views_and_streams` currently hard-codes `companypref.property = 'ENABLECASHFLOW'`. If the new feature needs a different preference, first change the implementation to store the preference name in feature configuration and use it when building enabled views. Without that code change, the new feature will use the Cash Forecasting company population.

5. Create the feature-enabled views and streams:

```sql
CALL create_views_and_streams('<feature_code>');
```

6. Create feature-specific wrapper procedures and tasks, or call the generic procedures directly:

```sql
CALL process_stream_changes('<feature_code>');
CALL export_data('<feature_code>');
```

   The supplied wrappers, task names, and notification procedure are Cash Forecasting-specific and hard-code `cf`; they are not automatically created for another feature.

7. Decide whether to reuse the active pod configuration and stage. `conf_pod` is shared rather than feature-specific, so every feature currently uses the same active pod, region, stage, and regional pod count.

8. Add notification/reporting support if needed, perform an initial export, and test insert, update, delete, retry, timeout, manifest, and multi-pod completion behavior before enabling the schedule.

The two-year cutoff is also hard-coded in the generic procedures. Supporting a different retention window for a new feature requires a configuration/code change.

## Incremental S3 Export

`export_data(p_feature)` performs one pod iteration:

1. It selects the active pod and feature configuration.
2. It allocates the next daily iteration for that pod and inserts an `export_manifest` row.
3. For each configured API view and company, it creates separate UPSERT and DELETE entries in `export_data_files`.
4. It assigns eligible tracking rows to the data-file entry and records their count.
5. It unloads data with `COPY INTO`, using a 256 MiB maximum file size, headers, and no query ID in generated file names.
6. It marks each file `Exported` or `Failed`, then writes the pod manifest.
7. It counts matching pod manifests and attempts to create the final `.done` object once the configured pod count is reached.

Upserts are read from the configured logical API view by matching `(cnyNumber, key)` to tracked `(cny_, record_)`. Delete files contain only `key` and `deleted_timestamp`.

Rows with no `data_file_id`, or rows attached to a `Failed` or `In-progress` file, are eligible for a later attempt. On failure, the data-file row stores the error and an array of the associated tracking-row IDs for diagnostics.

The export has a 60-minute application-level limit checked between company exports. If reached, iteration stops and the manifest is marked `Partial`; otherwise it is marked `Completed`. The procedure returns a summary plus a detailed debug log.

## Destinations

### Data and Control Files

Every pod refers to the local stage as `sage_ai_export_stage`, while the stage URL and AWS role vary by environment and region.

US environment destinations:

| Environment | S3 destination | Configuration note |
|---|---|---|
| Development | `s3://sail-mercury-intacct-data-extract-development/` | The standalone script configures this destination for sample pod `p308`. |
| Pre-production | `s3://sail-mercury-intacct-data-extract-pre-production/` | US pre-production destination; its pod-specific configuration is outside the dated migration files reviewed here. |
| Production | `s3://sail-mercury-intacct-data-extract-production/` | US production destination; its pod-specific configuration is outside the dated migration files reviewed here. |

Regional production destinations defined by the dated pod migrations:

| Region | Pods | S3 destination | Expected pods per iteration |
|---|---|---|---|
| AU | `p03`, `p103` | `s3://sail-mercury-intacct-data-extract-production-ap-southeast-2/` | 2 |
| EU | `p04`, `p104` | `s3://sail-mercury-intacct-data-extract-production-eu-west-1/` | 2 |
| CA | `p05`, `p105` | `s3://sail-mercury-intacct-data-extract-production-ca-central-1/` | 2 |

The storage integration's AWS role is environment/region-specific and must be permitted to access the corresponding bucket.

Within every destination, Cash Forecasting uses feature path `cash_forecasting` and data subdirectory `incoming`.

### Snowflake Operational State

- `cf_upsert_records` and `cf_delete_records` hold captured record keys and export assignments.
- `export_manifest` holds one row per feature/pod/date/iteration.
- `export_data_files` holds each attempted company/view/export-type file, its record count, status, error, and diagnostic tracking IDs.

These objects are created in the database and schema active when the common migration (or standalone `sage_ai_export.sql`) is run; the scripts do not fully qualify them.

### Operational Notifications

- Confluence run pages are created in space `OPS`, under parent page ID `5122359333`.
- Slack messages are sent through `SLACK_WEBHOOK_INTEGRATION` using the configured secret.

### S3 Naming and Manifests

The iteration token is `YYYYMMDD` plus a six-digit, zero-padded daily iteration number.

```text
Data prefix:
cash_forecasting/incoming/{company_id}/{VIEW_NAME}_{UPSERT|DELETE}_{YYYYMMDD}{IIIIII}_

Pod manifest:
cash_forecasting/{pod}.cashflow_data_{YYYYMMDD}{IIIIII}.json

Completion object:
cash_forecasting/cashflow_data_ready_{YYYYMMDD}{IIIIII}.done
```

Snowflake may create one or more Parquet objects beneath each data prefix. A pod manifest contains `export_date`, `pod_name`, `region`, `feature`, and a `files` array with view name, file prefix, export type, and record count. The `.done` object contains JSON metadata despite its extension and is written with `OVERWRITE = FALSE`; an error while creating it is logged and otherwise ignored, which makes concurrent last-pod attempts safe.

The completion object means that the expected pod manifests exist; it does not prove that every individual data-file export succeeded. The pod manifest does not include each file's Snowflake status or error message, and an iteration is marked `Completed` whenever it avoids the 60-minute timeout even if an individual file is `Failed`. Operational checks should therefore inspect `export_data_files.status` in addition to watching for the `.done` object.

## Multi-Pod Coordination

Every pod independently writes a manifest for the same date and zero-padded iteration. After writing its manifest, a pod counts matching manifest objects under the feature path. When that count is at least `total_pods_for_region`, it writes the completion object. Coordination therefore assumes that participating pods use the same daily iteration number.

## Tasks and Scheduling

The SQL defines this task graph:

```text
cf_task_consume_streams
  schedule: minute 1 every 4 hours, America/Los_Angeles
    -> cf_task_export_to_s3
       warehouse: MONITOR_WH
```

The `ALTER TASK ... RESUME` statements are intentionally commented out because an external task owned by Teja calls `cf_run_pipeline_with_notification()`. Running the setup SQL therefore defines/replaces the two tasks but does not enable them.

## Notifications and Run Logging

`cf_run_pipeline_with_notification()` runs stream processing and, only if that succeeds, the S3 export. It then:

- Creates a Confluence run page under `CF <year> / CF <year> - <month> / ... - <pod>` with status, summaries, errors, and the export debug log.
- Sends a Slack success/failure message and includes the Confluence page URL when publishing succeeded.
- Returns the pipeline status plus the Slack and Confluence responses.

This section requires pre-existing `SLACK_WEBHOOK_INTEGRATION` and `CONFLUENCE_ACCESS_INTEGRATION` external-access integrations. The SQL creates a restricted `SECRETS_DB.SECRETS` schema and placeholder secrets; the placeholder Slack token, Confluence username, and Confluence API token must be replaced before use. Confluence is configured for space `OPS` under parent page ID `5122359333`.

Notification publishing is best-effort reporting after the pipeline steps: the wrapper captures stream/export failures, but calls to Confluence or Slack are not wrapped in their own SQL exception handlers.

## Initial and Backfill Export

`initial_export(p_feature, p_cnys, p_viewnames, p_create_done, p_iteration)` bypasses streams and tracking tables and exports full UPSERT snapshots from selected API views. Empty/null company or view arrays mean all available values.

For source tables with a configured `whencreated_column`, the exported API view is filtered on `COALESCE(audit_createddatetime, audit_modifieddatetime)` from the start of the year two years before the current year. Tables without a configured creation column—currently `company`—are exported without a date cutoff. The helper `initial_export_copy` executes each `COPY INTO` and returns the unloaded row count.

The initial export does not create `export_manifest`, `export_data_files`, or a per-pod JSON manifest. If `p_create_done` is true, it directly creates the normal completion object for the requested iteration.
