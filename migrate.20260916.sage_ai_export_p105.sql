-- P105-specific Sage AI export configuration (CA region).
-- Run migrate.20260916.sage_ai_export_common.sql first, then run this file on P105.

CREATE STORAGE INTEGRATION IF NOT EXISTS sage_ai_s3_integration
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'S3'
    ENABLED = TRUE
    STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::533618318345:role/ia-sf-pipeline-ai-production-ca'
    STORAGE_ALLOWED_LOCATIONS = ('s3://sail-mercury-intacct-data-extract-production-ca-central-1/');

CREATE OR REPLACE STAGE sage_ai_export_stage
    STORAGE_INTEGRATION = sage_ai_s3_integration
    URL = 's3://sail-mercury-intacct-data-extract-production-ca-central-1/'
    FILE_FORMAT = (TYPE = PARQUET);

TRUNCATE TABLE conf_pod;

INSERT INTO conf_pod (pod_name, region, s3_stage, is_active, total_pods_for_region)
VALUES ('p105', 'CA', 'sage_ai_export_stage', TRUE, 2);
