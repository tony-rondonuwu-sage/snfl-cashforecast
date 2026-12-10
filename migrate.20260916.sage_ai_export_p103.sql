-- P103-specific Sage AI export configuration (AU region).
-- Run migrate.20260916.sage_ai_export_common.sql first, then run this file on P103.

CREATE STORAGE INTEGRATION IF NOT EXISTS sage_ai_s3_integration
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'S3'
    ENABLED = TRUE
    STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::533618318345:role/ia-sf-pipeline-ai-production-au'
    STORAGE_ALLOWED_LOCATIONS = ('s3://sail-mercury-intacct-data-extract-production-ap-southeast-2/');

CREATE OR REPLACE STAGE sage_ai_export_stage
    STORAGE_INTEGRATION = sage_ai_s3_integration
    URL = 's3://sail-mercury-intacct-data-extract-production-ap-southeast-2/'
    FILE_FORMAT = (TYPE = PARQUET);

TRUNCATE TABLE conf_pod;

INSERT INTO conf_pod (pod_name, region, s3_stage, is_active, total_pods_for_region)
VALUES ('p103', 'AU', 'sage_ai_export_stage', TRUE, 2);
