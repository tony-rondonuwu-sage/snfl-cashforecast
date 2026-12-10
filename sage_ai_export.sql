-- ============================================================================
-- SAGE AI DATA EXPORT PIPELINE - PART 1: TRACKING & STREAM CONSUMPTION
-- ============================================================================

-- ============================================================================
-- SECTION 0-A: STORAGE INTEGRATION AND EXTERNAL STAGE
-- ============================================================================

CREATE STORAGE INTEGRATION IF NOT EXISTS sage_ai_s3_integration
    TYPE = EXTERNAL_STAGE
    STORAGE_PROVIDER = 'S3'
    ENABLED = TRUE
    STORAGE_AWS_ROLE_ARN = 'arn:aws:iam::144866517101:role/ia-sf-pipeline-ai'
    STORAGE_ALLOWED_LOCATIONS = ('s3://sail-mercury-intacct-data-extract-development/'); 

CREATE OR REPLACE STAGE sage_ai_export_stage
    STORAGE_INTEGRATION = sage_ai_s3_integration
    URL = 's3://sail-mercury-intacct-data-extract-development/'
    FILE_FORMAT = (TYPE = PARQUET);

CREATE FILE FORMAT IF NOT EXISTS json_ff TYPE = JSON;


-- ============================================================================
-- SECTION 0-B: CONFIGURATION TABLES
-- ============================================================================

CREATE OR REPLACE TABLE conf_pod (
    pod_name VARCHAR(50) PRIMARY KEY,
    region VARCHAR(50) NOT NULL,
    s3_stage VARCHAR(255) NOT NULL,
    is_active BOOLEAN DEFAULT TRUE,
    total_pods_for_region NUMBER
);

CREATE OR REPLACE TABLE conf_feature (
    feature VARCHAR(50) PRIMARY KEY,
    description VARCHAR(255),
    s3_feature_path VARCHAR(255),
    s3_export_path VARCHAR(255),
    manifest_file_prefix VARCHAR(100)
);

CREATE OR REPLACE TABLE conf_streams (
    feature VARCHAR(50) NOT NULL,
    tablename VARCHAR(50) NOT NULL,
    extra_source_columns VARCHAR(500),
    extra_target_columns VARCHAR(500),
    extra_filter_to_records VARCHAR(500),
    whencreated_column VARCHAR(100),
    PRIMARY KEY (feature, tablename),
    FOREIGN KEY (feature) REFERENCES conf_feature(feature)
);

CREATE OR REPLACE TABLE conf_api_views (
    feature VARCHAR(50) NOT NULL,
    viewname VARCHAR(100) NOT NULL,
    tablename VARCHAR(50) NOT NULL,
    extra_filter VARCHAR(500),
    PRIMARY KEY (feature, viewname),
    FOREIGN KEY (feature) REFERENCES conf_feature(feature)
);

INSERT INTO conf_pod (pod_name, region, s3_stage, total_pods_for_region)
SELECT 'p308', 'US', 'sage_ai_export_stage', 2
WHERE NOT EXISTS (SELECT 1 FROM conf_pod WHERE pod_name = 'p308');

INSERT INTO conf_feature (feature, description, s3_feature_path, s3_export_path, manifest_file_prefix)
SELECT 'cf', 'Cash Forecasting', 'cash_forecasting', 'incoming', 'cashflow_data'
WHERE NOT EXISTS (SELECT 1 FROM conf_feature WHERE feature = 'cf');

MERGE INTO conf_streams AS target
USING (
    SELECT * FROM VALUES
        ('cf', 'prrecord', 'recordtype', 'recordtype', 'recordtype IN (''pp'', ''pi'', ''rp'', ''rr'', ''ro'', ''ri'')', 'auwhencreated'),
        ('cf', 'prentry', 'recordtype', 'recordtype', 'recordtype IN (''pp'', ''pi'', ''rp'', ''rr'', ''ro'', ''ri'')', 'whencreated'),
        ('cf', 'customer', NULL, NULL, NULL, 'whencreated'),
        ('cf', 'vendor', NULL, NULL, NULL, 'whencreated'),
        ('cf', 'term', 'modulekey', 'module', 'modulekey is not null', 'whencreated'),
        ('cf', 'company', NULL, NULL, NULL, NULL),
        ('cf', 'location', NULL, NULL, NULL, 'whencreated'),
        ('cf', 'pymtdetail', 'modulekey', 'module', NULL, 'whencreated')
    AS src (feature, tablename, extra_source_columns, extra_target_columns, extra_filter_to_records, whencreated_column)
) AS source
ON target.feature = source.feature AND target.tablename = source.tablename
WHEN NOT MATCHED THEN
    INSERT (feature, tablename, extra_source_columns, extra_target_columns, extra_filter_to_records, whencreated_column)
    VALUES (source.feature, source.tablename, source.extra_source_columns, source.extra_target_columns, source.extra_filter_to_records, source.whencreated_column);

MERGE INTO conf_api_views AS target
USING (
    SELECT * FROM VALUES
        ('cf', 'accounts_receivable_invoice', 'prrecord', 'recordtype IN (''ri'')'),
        ('cf', 'accounts_receivable_invoice_line', 'prentry', 'recordtype IN (''ri'')'),
        ('cf', 'accounts_receivable_payment', 'prrecord', 'recordtype IN (''rp'', ''rr'', ''ro'')'),
        ('cf', 'accounts_receivable_payment_line', 'prentry', 'recordtype IN (''rp'', ''rr'', ''ro'')'),
        ('cf', 'accounts_receivable_payment_detail', 'pymtdetail', 'module = ''4.AR'''),
        ('cf', 'accounts_receivable_customer', 'customer', NULL),
        ('cf', 'accounts_payable_bill', 'prrecord', 'recordtype IN (''pi'')'),
        ('cf', 'accounts_payable_bill_line', 'prentry', 'recordtype IN (''pi'')'),
        ('cf', 'accounts_payable_payment', 'prrecord', 'recordtype IN (''pp'')'),
        ('cf', 'accounts_payable_payment_line', 'prentry', 'recordtype IN (''pp'')'),
        ('cf', 'accounts_payable_payment_detail', 'pymtdetail', 'module = ''3.AP'''),
        ('cf', 'accounts_payable_vendor', 'vendor', NULL),
        ('cf', 'accounts_receivable_term', 'term', 'module = ''4.AR'''),
        ('cf', 'accounts_payable_term', 'term', 'module = ''3.AP'''),
        ('cf', 'company_config_company_preference', 'company', NULL),
        ('cf', 'company_config_location', 'location', NULL)
    AS src (feature, viewname, tablename, extra_filter)
) AS source
ON target.feature = source.feature AND target.viewname = source.viewname
WHEN NOT MATCHED THEN
    INSERT (feature, viewname, tablename, extra_filter)
    VALUES (source.feature, source.viewname, source.tablename, source.extra_filter);

-- ============================================================================
-- SECTION 1: EXPORT TRACKING TABLES (must be created before tracking tables)
-- ============================================================================

CREATE OR REPLACE TABLE export_manifest (
    id NUMBER AUTOINCREMENT PRIMARY KEY,
    date DATE NOT NULL,
    iteration NUMBER NOT NULL,
    export_timestamp TIMESTAMP_NTZ NOT NULL,
    manifest_file_name VARCHAR(255) NOT NULL,
    pod_name VARCHAR(50) NOT NULL,
    feature VARCHAR(50) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'In-progress',
    created_at TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

CREATE OR REPLACE TABLE export_data_files (
    id NUMBER AUTOINCREMENT PRIMARY KEY,
    manifest_file_id NUMBER NOT NULL REFERENCES export_manifest(id),
    view_name VARCHAR(100) NOT NULL,
    file_path VARCHAR(500) NOT NULL,
    record_count NUMBER,
    export_type VARCHAR(10) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'In-progress',
    error_message VARCHAR(2000),
    upsert_record_ids ARRAY,
    delete_record_ids ARRAY,
    created_at TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);


-- ============================================================================
-- SECTION 2: STREAM TRACKING TABLES
-- ============================================================================

CREATE OR REPLACE TABLE cf_upsert_records (
    id NUMBER AUTOINCREMENT PRIMARY KEY,
    cny_ NUMBER(15) NOT NULL,
    record_ NUMBER(15) NOT NULL,    
    tablename VARCHAR(50) NOT NULL,
    recordtype VARCHAR(50),
    module VARCHAR(50),
    operation_type CHAR(1) NOT NULL,
    stream_ts TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    data_file_id NUMBER REFERENCES export_data_files(id)
);

CREATE OR REPLACE TABLE cf_delete_records (
    id NUMBER AUTOINCREMENT PRIMARY KEY,
    cny_ NUMBER(15) NOT NULL,
    record_ NUMBER(15) NOT NULL,    
    tablename VARCHAR(50) NOT NULL,
    recordtype VARCHAR(50),
    module VARCHAR(50),
    stream_ts TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP(),
    data_file_id NUMBER REFERENCES export_data_files(id)
);

-- ============================================================================
-- SECTION 3: VIEWS AND STREAMS FOR CASHFORECASTING-ENABLED COMPANIES
-- ============================================================================
DROP PROCEDURE IF EXISTS create_views_and_streams(VARCHAR);
CREATE OR REPLACE PROCEDURE create_views_and_streams(p_feature VARCHAR, p_tablename VARCHAR DEFAULT NULL)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_tablename VARCHAR;
    v_cny_col_name VARCHAR;
    v_view_name VARCHAR;
    v_stream_name VARCHAR;
    v_sql VARCHAR;
    v_count INTEGER DEFAULT 0;
    res RESULTSET;
BEGIN
    IF (p_tablename IS NOT NULL) THEN
        res := (SELECT tablename FROM conf_streams WHERE feature = :p_feature AND tablename = :p_tablename);
    ELSE
        res := (SELECT tablename FROM conf_streams WHERE feature = :p_feature);
    END IF;
    FOR rec IN res DO
        v_tablename := rec.tablename;
        v_cny_col_name := CASE WHEN v_tablename = 'company' THEN 'record_' ELSE 'cny_' END;
        v_view_name := p_feature || '_enabled_' || v_tablename;
        v_stream_name := p_feature || '_enabled_st_' || v_tablename;
        v_sql := 'CREATE OR REPLACE VIEW ' || v_view_name || ' AS ' ||
                 'SELECT m1.* FROM ICRW_SCHEMA.' || v_tablename || ' m1 ' ||
                 'INNER JOIN ICRW_SCHEMA.companypref cp ' ||
                 'ON m1.' || v_cny_col_name || ' = cp.cny_ ' ||
                 'AND cp.property = ''ENABLECASHFLOW'' ' ||
                 'AND cp.value = ''T''';
        EXECUTE IMMEDIATE v_sql;

        v_sql := 'CREATE OR REPLACE STREAM ' || v_stream_name || ' ON VIEW ' || v_view_name;
        EXECUTE IMMEDIATE v_sql;

        v_count := v_count + 1;
    END FOR;

    RETURN 'Created ' || v_count || ' views and streams for feature: ' || p_feature;
END;
$$;

--To do Process streams first before recreating views and streams
CALL create_views_and_streams('cf');

-- ============================================================================
-- SECTION 4: PROCEDURE & TASK - CONSUME STREAMS
-- ============================================================================

CREATE OR REPLACE PROCEDURE process_stream_changes(p_feature VARCHAR)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_tablename VARCHAR;
    v_cny_col_name VARCHAR;
    v_stream_name VARCHAR;
    v_extra_col VARCHAR;
    v_extra_val VARCHAR;
    v_extra_filter VARCHAR;
    v_whencreated_column VARCHAR;
    v_whencreated_filter VARCHAR;
    v_upsert_count INTEGER;
    v_delete_count INTEGER;
    v_result VARCHAR DEFAULT '';
    v_upsert_table VARCHAR;
    v_delete_table VARCHAR;
    res RESULTSET;
BEGIN
    v_upsert_table := p_feature || '_upsert_records';
    v_delete_table := p_feature || '_delete_records';
    
    res := (SELECT tablename, extra_source_columns, extra_target_columns, extra_filter_to_records, whencreated_column FROM conf_streams WHERE feature = :p_feature);
    FOR rec IN res DO
        v_tablename := rec.tablename;
        v_cny_col_name := CASE WHEN v_tablename = 'company' THEN 'record_' ELSE 'cny_' END;
        v_stream_name := p_feature || '_enabled_st_' || v_tablename;
        
        v_extra_col := CASE WHEN rec.extra_target_columns IS NOT NULL THEN ', ' || rec.extra_target_columns ELSE '' END;
        v_extra_val := CASE WHEN rec.extra_source_columns IS NOT NULL THEN ', m1.' || rec.extra_source_columns ELSE '' END;
        v_extra_filter := CASE WHEN rec.extra_filter_to_records IS NOT NULL THEN ' AND m1.' || rec.extra_filter_to_records ELSE '' END;
        v_whencreated_column := rec.whencreated_column;
        v_whencreated_filter := CASE WHEN v_whencreated_column IS NOT NULL THEN ' AND COALESCE(m1.' || v_whencreated_column || ', m1.whenmodified) >= DATE_TRUNC(''year'', DATEADD(year, -2, CURRENT_DATE()))' ELSE '' END;
        
        BEGIN
            BEGIN TRANSACTION;
            
            EXECUTE IMMEDIATE 
                'INSERT INTO ' || v_upsert_table || ' (cny_, record_, tablename' || v_extra_col || ', operation_type) ' ||
                'SELECT m1.' || v_cny_col_name || ', m1.record_, ''' || v_tablename || '''' || v_extra_val || ', ' ||
                'CASE WHEN m1.METADATA$ISUPDATE = TRUE THEN ''U'' ELSE ''I'' END ' ||
                'FROM ' || v_stream_name || ' m1 WHERE m1.METADATA$ACTION = ''INSERT''' || v_extra_filter || v_whencreated_filter;
            v_upsert_count := SQLROWCOUNT;
            
            EXECUTE IMMEDIATE 
                'INSERT INTO ' || v_delete_table || ' (cny_, record_, tablename' || v_extra_col || ') ' ||
                'SELECT m1.' || v_cny_col_name || ', m1.record_, ''' || v_tablename || '''' || v_extra_val || ' ' ||
                'FROM ' || v_stream_name || ' m1 WHERE m1.METADATA$ACTION = ''DELETE'' AND m1.METADATA$ISUPDATE = FALSE' || v_extra_filter ||
                ' AND CASE ' ||
                'WHEN NOT EXISTS (SELECT 1 FROM ' || v_upsert_table || ' u WHERE u.tablename = ''' || v_tablename || ''' AND u.cny_ = m1.' || v_cny_col_name || ' AND u.record_ = m1.record_ AND u.data_file_id IS NULL AND u.operation_type = ''I'') THEN TRUE ' ||
                'WHEN NOT EXISTS (SELECT 1 FROM ICRW_SCHEMA.' || v_tablename || ' src WHERE src.' || v_cny_col_name || ' = m1.' || v_cny_col_name || ' AND src.record_ = m1.record_) THEN TRUE ' ||
                'ELSE FALSE END';
            v_delete_count := SQLROWCOUNT;
            
            COMMIT;
            
            v_result := v_result || IFF(v_result != '', ', ', '') || UPPER(v_tablename) || '(' || v_upsert_count || ' upserts, ' || v_delete_count || ' deletes)';
        EXCEPTION
            WHEN OTHER THEN
                ROLLBACK;
                v_result := v_result || IFF(v_result != '', ', ', '') || UPPER(v_tablename) || '(ERROR: ' || SQLERRM || ')';
        END;
    END FOR;
    
    RETURN 'Processed [' || p_feature || ']: ' || v_result;
END;
$$;

CREATE OR REPLACE PROCEDURE cf_process_stream_changes()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_result STRING;
BEGIN
    CALL process_stream_changes('cf') INTO v_result;
    RETURN v_result;
END;
$$;

CREATE OR REPLACE TASK cf_task_consume_streams
    SCHEDULE = 'USING CRON 1 */4 * * * America/Los_Angeles'
AS
    CALL cf_process_stream_changes();


-- ============================================================================
-- SAGE AI DATA EXPORT PIPELINE - PART 2: STORAGE, EXPORT & MANIFESTS
-- ============================================================================

-- ============================================================================
-- SECTION 5: PROCEDURE - EXPORT DATA TO S3
-- ============================================================================

CREATE OR REPLACE PROCEDURE export_data(p_feature VARCHAR)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_export_timestamp TIMESTAMP_NTZ := DATE_TRUNC('SECOND', CURRENT_TIMESTAMP());
    v_export_date_iter VARCHAR;
    v_export_date DATE := CURRENT_DATE();
    v_iteration NUMBER;
    v_iteration_padded VARCHAR;
    v_manifest_id NUMBER;
    v_manifest_file_name VARCHAR;
    v_pod_name VARCHAR;
    v_region VARCHAR;
    v_s3_stage VARCHAR;
    v_total_pods_for_region NUMBER;
    v_s3_feature_path VARCHAR;
    v_s3_export_path VARCHAR;
    v_manifest_file_prefix VARCHAR;
    v_final_manifest_name VARCHAR;
    v_data_file_content VARIANT;
    v_all_pods_complete BOOLEAN;
    v_manifest_count NUMBER DEFAULT 0;
    v_viewname VARCHAR;
    v_export_name VARCHAR;
    v_tablename VARCHAR;
    v_extra_filter_clause VARCHAR;
    v_base_filter VARCHAR;
    v_cny NUMBER;
    v_sql VARCHAR;
    v_file_path VARCHAR;
    v_data_file_id NUMBER;
    v_result VARCHAR DEFAULT '';
    v_debug VARCHAR DEFAULT '';
    v_upsert_table VARCHAR;
    v_delete_table VARCHAR;
    v_start_time TIMESTAMP_NTZ := CURRENT_TIMESTAMP();
    v_timeout_minutes NUMBER := 60;
    v_timed_out BOOLEAN := FALSE;
    res RESULTSET;
    res2 RESULTSET;
BEGIN
    v_upsert_table := p_feature || '_upsert_records';
    v_delete_table := p_feature || '_delete_records';
    v_debug := '[1] Starting export_data, feature=' || p_feature || '\n';
    
    SELECT pod_name, region, s3_stage, total_pods_for_region INTO v_pod_name, v_region, v_s3_stage, v_total_pods_for_region FROM conf_pod WHERE is_active = TRUE LIMIT 1;
    v_debug := v_debug || '[2] pod_name=' || v_pod_name || ', region=' || v_region || ', s3_stage=' || v_s3_stage || ', total_pods_for_region=' || v_total_pods_for_region || '\n';
    
    SELECT s3_feature_path, s3_export_path, manifest_file_prefix INTO v_s3_feature_path, v_s3_export_path, v_manifest_file_prefix FROM conf_feature WHERE feature = :p_feature;
    v_debug := v_debug || '[3] s3_feature_path=' || v_s3_feature_path || ', s3_export_path=' || v_s3_export_path || ', manifest_file_prefix=' || v_manifest_file_prefix || '\n';
    
    SELECT COALESCE(MAX(iteration), 0) + 1 INTO v_iteration 
    FROM export_manifest WHERE date = :v_export_date AND pod_name = :v_pod_name AND feature = :p_feature;
    v_iteration_padded := LPAD(TO_VARCHAR(v_iteration), 6, '0');
    v_export_date_iter := TO_VARCHAR(v_export_date, 'YYYYMMDD') || v_iteration_padded;
    v_debug := v_debug || '[4] iteration=' || v_iteration || ', iteration_padded=' || v_iteration_padded || '\n';
    
    v_manifest_file_name := v_pod_name || '.' || v_manifest_file_prefix || '_' || v_export_date_iter;
    v_debug := v_debug || '[5] manifest_file_name=' || v_manifest_file_name || '\n';
    
    INSERT INTO export_manifest (date, iteration, export_timestamp, manifest_file_name, pod_name, feature)
    VALUES (:v_export_date, :v_iteration, :v_export_timestamp, :v_manifest_file_name, :v_pod_name, :p_feature);
    v_debug := v_debug || '[6] Inserted into export_manifest\n';
    
    SELECT MAX(id) INTO v_manifest_id FROM export_manifest 
    WHERE export_timestamp = :v_export_timestamp AND pod_name = :v_pod_name AND feature = :p_feature;
    v_debug := v_debug || '[7] manifest_id=' || v_manifest_id || '\n';
    
    res2 := (SELECT viewname, tablename, extra_filter FROM conf_api_views WHERE feature = :p_feature);
    FOR rec IN res2 DO
        v_viewname := rec.viewname;
        v_export_name := UPPER(rec.viewname);
        v_tablename := rec.tablename;
        v_extra_filter_clause := IFF(rec.extra_filter IS NOT NULL, ' AND ' || rec.extra_filter, '');
        v_base_filter := 'tablename = ''' || v_tablename || ''' AND (data_file_id IS NULL OR data_file_id IN (SELECT id FROM export_data_files WHERE status IN (''Failed'', ''In-progress'')))' || v_extra_filter_clause;
        v_debug := v_debug || '[8] Processing view=' || v_viewname || ', tablename=' || v_tablename || '\n';
        v_debug := v_debug || '[8a] base_filter=' || v_base_filter || '\n';
        
        v_sql := 'SELECT DISTINCT cny_ FROM ' || v_upsert_table || ' WHERE ' || v_base_filter;
        v_debug := v_debug || '[9] Upsert SQL=' || v_sql || '\n';
        res := (EXECUTE IMMEDIATE :v_sql);
        FOR cny_rec IN res DO
            IF (DATEDIFF('minute', v_start_time, CURRENT_TIMESTAMP()) >= v_timeout_minutes) THEN
                v_timed_out := TRUE;
                v_debug := v_debug || '[TIMEOUT] Exceeded ' || v_timeout_minutes || ' minutes during upsert CNY loop\n';
                BREAK;
            END IF;
            v_cny := cny_rec.cny_;
            v_file_path := v_s3_feature_path || '/' || v_s3_export_path || '/' || v_cny || '/' || v_export_name || '_UPSERT_' || v_export_date_iter || '_';
            v_debug := v_debug || '[10] Processing upsert cny_=' || v_cny || ', file_path=' || v_file_path || '\n';
            
            INSERT INTO export_data_files (manifest_file_id, view_name, file_path, export_type)
            VALUES (:v_manifest_id, :v_viewname, :v_file_path, 'UPSERT');
            
            SELECT MAX(id) INTO v_data_file_id FROM export_data_files WHERE manifest_file_id = :v_manifest_id AND file_path = :v_file_path;
            v_debug := v_debug || '[11] data_file_id=' || v_data_file_id || '\n';
            
            v_sql := 'UPDATE ' || v_upsert_table || ' SET data_file_id = ' || v_data_file_id || 
                     ' WHERE cny_ = ''' || v_cny || ''' AND ' || v_base_filter;
            v_debug := v_debug || '[12] Update upsert SQL=' || v_sql || '\n';
            EXECUTE IMMEDIATE v_sql;
            
            v_sql := 'UPDATE export_data_files SET record_count = ' ||
                     '(SELECT COUNT(*) FROM ' || v_upsert_table || ' WHERE data_file_id = ' || v_data_file_id || ') ' ||
                     'WHERE id = ' || v_data_file_id;
            EXECUTE IMMEDIATE v_sql;
            
            BEGIN
                v_sql := 'COPY INTO @' || v_s3_stage || '/' || v_file_path || ' ' ||
                         'FROM (SELECT v.* FROM ' || v_viewname || ' v ' ||
                         'WHERE v.cnyNumber = ''' || v_cny || ''' ' ||
                         'AND (TO_NUMBER(v.cnyNumber), TO_NUMBER(v.key)) IN (SELECT cny_, record_ FROM ' || v_upsert_table || ' WHERE data_file_id = ' || v_data_file_id || ')) ' ||
                         'MAX_FILE_SIZE = 268435456 ' ||
                         'INCLUDE_QUERY_ID = FALSE ' ||
                         'HEADER = TRUE';
                v_debug := v_debug || '[13] Export SQL=' || v_sql || '\n';
                EXECUTE IMMEDIATE v_sql;
                UPDATE export_data_files SET status = 'Exported' WHERE id = :v_data_file_id;
                v_debug := v_debug || '[14] Export successful for upsert\n';
            EXCEPTION
                WHEN OTHER THEN
                    v_debug := v_debug || '[14-ERR] Export failed: ' || SQLERRM || '\n';
                    v_sql := 'UPDATE export_data_files SET status = ''Failed'', error_message = ''' || SQLERRM || ''', ' ||
                             'upsert_record_ids = (SELECT ARRAY_AGG(id) FROM ' || v_upsert_table || ' WHERE data_file_id = ' || v_data_file_id || ') ' ||
                             'WHERE id = ' || v_data_file_id;
                    EXECUTE IMMEDIATE v_sql;
            END;
        END FOR;
        
        IF (v_timed_out) THEN
            BREAK;
        END IF;
        v_sql := 'SELECT DISTINCT cny_ FROM ' || v_delete_table || ' WHERE ' || v_base_filter;
        v_debug := v_debug || '[15] Delete SQL=' || v_sql || '\n';
        res := (EXECUTE IMMEDIATE :v_sql);
        FOR cny_rec IN res DO
            IF (DATEDIFF('minute', v_start_time, CURRENT_TIMESTAMP()) >= v_timeout_minutes) THEN
                v_timed_out := TRUE;
                v_debug := v_debug || '[TIMEOUT] Exceeded ' || v_timeout_minutes || ' minutes during delete CNY loop\n';
                BREAK;
            END IF;
            v_cny := cny_rec.cny_;
            v_file_path := v_s3_feature_path || '/' || v_s3_export_path || '/' || v_cny || '/' || v_export_name || '_DELETE_' || v_export_date_iter || '_';
            v_debug := v_debug || '[16] Processing delete cny_=' || v_cny || ', file_path=' || v_file_path || '\n';
            
            INSERT INTO export_data_files (manifest_file_id, view_name, file_path, export_type)
            VALUES (:v_manifest_id, :v_viewname, :v_file_path, 'DELETE');
            
            SELECT MAX(id) INTO v_data_file_id FROM export_data_files WHERE manifest_file_id = :v_manifest_id AND file_path = :v_file_path;
            v_debug := v_debug || '[17] data_file_id=' || v_data_file_id || '\n';
            
            v_sql := 'UPDATE ' || v_delete_table || ' SET data_file_id = ' || v_data_file_id || 
                     ' WHERE cny_ = ''' || v_cny || ''' AND ' || v_base_filter;
            v_debug := v_debug || '[18] Update delete SQL=' || v_sql || '\n';
            EXECUTE IMMEDIATE v_sql;
            
            v_sql := 'UPDATE export_data_files SET record_count = ' ||
                     '(SELECT COUNT(*) FROM ' || v_delete_table || ' WHERE data_file_id = ' || v_data_file_id || ') ' ||
                     'WHERE id = ' || v_data_file_id;
            EXECUTE IMMEDIATE v_sql;
            
            BEGIN
                v_sql := 'COPY INTO @' || v_s3_stage || '/' || v_file_path || ' ' ||
                         'FROM (SELECT record_ key, stream_ts deleted_timestamp FROM ' || v_delete_table || ' ' ||
                         'WHERE data_file_id = ' || v_data_file_id || ') ' ||
                         'MAX_FILE_SIZE = 268435456 ' ||
                         'INCLUDE_QUERY_ID = FALSE ' ||
                         'HEADER = TRUE';
                v_debug := v_debug || '[19] Export SQL=' || v_sql || '\n';
                EXECUTE IMMEDIATE v_sql;
                UPDATE export_data_files SET status = 'Exported' WHERE id = :v_data_file_id;
                v_debug := v_debug || '[20] Export successful for delete\n';
            EXCEPTION
                WHEN OTHER THEN
                    v_debug := v_debug || '[20-ERR] Export failed: ' || SQLERRM || '\n';
                    v_sql := 'UPDATE export_data_files SET status = ''Failed'', error_message = ''' || SQLERRM || ''', ' ||
                             'delete_record_ids = (SELECT ARRAY_AGG(id) FROM ' || v_delete_table || ' WHERE data_file_id = ' || v_data_file_id || ') ' ||
                             'WHERE id = ' || v_data_file_id;
                    EXECUTE IMMEDIATE v_sql;
            END;
        END FOR;
        
        v_result := v_result || IFF(v_result != '', ', ', '') || v_viewname;
        IF (v_timed_out) THEN
            BREAK;
        END IF;
    END FOR;
    
    IF (v_timed_out) THEN
        UPDATE export_manifest SET status = 'Partial' WHERE id = :v_manifest_id;
        v_debug := v_debug || '[21] Partial export due to timeout. manifest_id=' || v_manifest_id || '\n';
    ELSE
        UPDATE export_manifest SET status = 'Completed' WHERE id = :v_manifest_id;
        v_debug := v_debug || '[21] Completed export. manifest_id=' || v_manifest_id || '\n';
    END IF;

    v_final_manifest_name := v_manifest_file_prefix || '_ready_' || TO_VARCHAR(v_export_date, 'YYYYMMDD') || v_iteration_padded || '.done';
    v_debug := v_debug || '[22] final_manifest_name=' || v_final_manifest_name || '\n';

    SELECT OBJECT_CONSTRUCT(
        'export_date', :v_export_date,
        'pod_name', :v_pod_name,
        'region', :v_region,
        'feature', :p_feature,
        'files', ARRAY_AGG(OBJECT_CONSTRUCT(
            'view_name', edf.view_name,
            'file_path', edf.file_path,
            'export_type', edf.export_type,
            'record_count', edf.record_count
        ))
    ) INTO v_data_file_content
    FROM export_data_files edf
    WHERE edf.manifest_file_id = :v_manifest_id;
    v_debug := v_debug || '[23] data_file_content=' || TO_VARCHAR(v_data_file_content) || '\n';

    v_sql := 'COPY INTO @' || v_s3_stage || '/' || v_s3_feature_path || '/' || v_manifest_file_name || '.json ' ||
        'FROM (SELECT PARSE_JSON(''' || TO_VARCHAR(v_data_file_content) || ''')) FILE_FORMAT = (TYPE = JSON COMPRESSION = NONE) SINGLE = TRUE OVERWRITE = TRUE';
    v_debug := v_debug || '[24] Manifest COPY SQL=' || v_sql || '\n';
    EXECUTE IMMEDIATE v_sql;
    v_debug := v_debug || '[25] Manifest JSON file written successfully\n';

    v_sql := 'SELECT COUNT(DISTINCT METADATA$FILENAME) FROM @' || v_s3_stage || '/' || v_s3_feature_path || '/ (FILE_FORMAT => ''json_ff'', PATTERN => ''.*\\.json.*'') WHERE METADATA$FILENAME RLIKE ''' || v_s3_feature_path || '/p.*\\.' || v_manifest_file_prefix || '_' || TO_VARCHAR(v_export_date, 'YYYYMMDD') || v_iteration_padded || '.*\\.json.*''';
    v_debug := v_debug || '[26] LS SQL=' || v_sql || '\n';
    EXECUTE IMMEDIATE v_sql;
    SELECT $1 INTO v_manifest_count FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));
    v_debug := v_debug || '[27] manifest_count=' || v_manifest_count || ', total_pods_for_region=' || v_total_pods_for_region || '\n';

    v_all_pods_complete := (v_manifest_count >= v_total_pods_for_region);
    v_debug := v_debug || '[28] all_pods_complete=' || IFF(v_all_pods_complete, 'TRUE', 'FALSE') || '\n';

    IF (v_all_pods_complete) THEN
        BEGIN
            v_sql := 'COPY INTO @' || v_s3_stage || '/' || v_s3_feature_path || '/' || v_final_manifest_name || ' ' ||
                'FROM (SELECT OBJECT_CONSTRUCT(' ||
                '''export_date'', ''' || v_export_date || ''',' ||
                '''region'', ''' || v_region || ''',' ||
                '''status'', ''COMPLETE'',' ||
                '''created_at'', CURRENT_TIMESTAMP()' ||
                ')) FILE_FORMAT = (TYPE = JSON COMPRESSION = NONE) SINGLE = TRUE OVERWRITE = FALSE';
            v_debug := v_debug || '[29] Final manifest COPY SQL=' || v_sql || '\n';
            EXECUTE IMMEDIATE v_sql;
            v_debug := v_debug || '[30] Final manifest written successfully\n';
        EXCEPTION
            WHEN OTHER THEN
                v_debug := v_debug || '[30-IGNORED] Final manifest write failed: ' || SQLERRM || '\n';
        END;
    ELSE
        v_debug := v_debug || '[29] Skipping final manifest - not all pods complete\n';
    END IF;

    v_debug := v_debug || '[31] Completed export_data\n';
    RETURN '[' || p_feature || '] Manifest: ' || v_manifest_file_name || ' | All pods complete: ' || v_all_pods_complete || ' | Exported: ' || v_result || '\n\n--- DEBUG LOG ---\n' || v_debug;
END;
$$;

CREATE OR REPLACE PROCEDURE cf_export_to_s3()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_result STRING;
BEGIN
    CALL export_data('cf') INTO v_result;
    RETURN v_result;
END;
$$;

CREATE OR REPLACE TASK cf_task_export_to_s3
    WAREHOUSE = MONITOR_WH
    AFTER cf_task_consume_streams
AS
    CALL cf_export_to_s3();

-- ============================================================================
-- SECTION 6: ENABLE TASKS
-- ============================================================================

-- Commenting this out because Teja has a task to call cf_run_pipeline_with_notification
-- ALTER TASK cf_task_export_to_s3 RESUME;
-- ALTER TASK cf_task_consume_streams RESUME;


-- ============================================================================
-- SECTION 7: NOTIFICATIONS (SLACK + CONFLUENCE)
-- ============================================================================

-- 7a. Secrets DB (ACCOUNTADMIN only)
CREATE DATABASE IF NOT EXISTS SECRETS_DB;
REVOKE ALL PRIVILEGES ON DATABASE SECRETS_DB FROM ROLE PUBLIC;
CREATE SCHEMA IF NOT EXISTS SECRETS_DB.SECRETS WITH MANAGED ACCESS;
REVOKE ALL PRIVILEGES ON SCHEMA SECRETS_DB.SECRETS FROM ROLE PUBLIC;

-- 7b. Secrets (token only, never full URLs or passwords)
CREATE OR REPLACE SECRET SECRETS_DB.SECRETS.SLACK_WEBHOOK_SECRET
  TYPE = GENERIC_STRING
  SECRET_STRING = '<YOUR_SLACK_WEBHOOK_TOKEN>';

CREATE OR REPLACE SECRET SECRETS_DB.SECRETS.CONFLUENCE_CREDS
  TYPE = PASSWORD
  USERNAME = '<YOUR_CONFLUENCE_USERNAME>'
  PASSWORD = '<YOUR_CONFLUENCE_API_TOKEN>';

-- 7c. Python UDF for Slack messaging (uses external access integration)
CREATE OR REPLACE FUNCTION send_slack_notification(message STRING)
RETURNS STRING
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'send_message'
EXTERNAL_ACCESS_INTEGRATIONS = (SLACK_WEBHOOK_INTEGRATION)
SECRETS = ('slack_secret' = SECRETS_DB.SECRETS.SLACK_WEBHOOK_SECRET)
PACKAGES = ('requests')
AS
$$
import requests
import _snowflake

def send_message(message):
    token = _snowflake.get_generic_secret_string('slack_secret')
    url = f'https://hooks.slack.com/services/{token}'
    payload = {'text': message}
    resp = requests.post(url, json=payload, timeout=30)
    return f'Status: {resp.status_code}, Body: {resp.text}'
$$;

-- 7d. Python UDF for Confluence publishing (hierarchical: year > month > pod > run)
CREATE OR REPLACE FUNCTION publish_to_confluence(
    pod_name STRING, run_status STRING, run_date STRING, run_ts STRING,
    iteration STRING, stream_result STRING, export_summary STRING,
    manifest_name STRING, pods_status STRING, debug_log STRING,
    error_step STRING, error_message STRING
)
RETURNS STRING
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'publish'
EXTERNAL_ACCESS_INTEGRATIONS = (CONFLUENCE_ACCESS_INTEGRATION)
SECRETS = ('confluence_creds' = SECRETS_DB.SECRETS.CONFLUENCE_CREDS)
PACKAGES = ('requests')
AS
$$
import requests
import _snowflake
import json
import datetime

BASE_URL = 'https://intacct.atlassian.net/wiki/rest/api'
SPACE_KEY = 'OPS'
PARENT_PAGE_ID = '5122359333'

def get_session():
    creds = _snowflake.get_username_password('confluence_creds')
    s = requests.Session()
    s.auth = (creds.username, creds.password)
    s.headers.update({'Content-Type': 'application/json', 'Accept': 'application/json'})
    return s

def find_child_page(session, parent_id, title):
    url = f'{BASE_URL}/content/{parent_id}/child/page'
    start = 0
    while True:
        params = {'limit': 50, 'start': start}
        resp = session.get(url, params=params, timeout=30)
        if resp.status_code != 200:
            return None
        data = resp.json()
        results = data.get('results', [])
        for r in results:
            if r['title'] == title:
                return r['id']
        if len(results) < 50:
            break
        start += 50
    return None

def create_page(session, parent_id, title, body_html):
    url = f'{BASE_URL}/content'
    payload = {
        'type': 'page',
        'title': title,
        'space': {'key': SPACE_KEY},
        'ancestors': [{'id': str(parent_id)}],
        'body': {'storage': {'value': body_html, 'representation': 'storage'}}
    }
    resp = session.post(url, json=payload, timeout=30)
    return resp

def set_full_width(session, page_id):
    url = f'{BASE_URL}/content/{page_id}/property/content-appearance-published'
    payload = {
        'key': 'content-appearance-published',
        'value': {'appearance': 'full-width'},
        'version': {'number': 1}
    }
    resp = session.post(url, json=payload, timeout=15)
    if resp.status_code not in (200, 201):
        url2 = f'{BASE_URL}/content/{page_id}/property/content-appearance-draft'
        payload2 = {
            'key': 'content-appearance-draft',
            'value': {'appearance': 'full-width'},
            'version': {'number': 1}
        }
        session.post(url2, json=payload2, timeout=15)

def find_or_create(session, parent_id, title):
    page_id = find_child_page(session, parent_id, title)
    if page_id:
        return page_id, None
    resp = create_page(session, parent_id, title, f'<p>{title}</p>')
    if resp.status_code in (200, 201):
        return resp.json()['id'], None
    return None, f'{resp.status_code}: {resp.text[:300]}'

def build_html(pod_name, run_status, run_date, run_ts, iteration, stream_result,
               export_summary, manifest_name, pods_status, debug_log, error_step, error_message):
    status_color = '#2e7d32' if run_status == 'SUCCESS' else '#c62828'
    status_icon = '&#9989;' if run_status == 'SUCCESS' else '&#10060;'
    content = f'''
    <ac:structured-macro ac:name="panel" ac:schema-version="1">
      <ac:parameter ac:name="borderColor">{status_color}</ac:parameter>
      <ac:parameter ac:name="titleBGColor">{status_color}</ac:parameter>
      <ac:parameter ac:name="titleColor">#ffffff</ac:parameter>
      <ac:parameter ac:name="title">{status_icon} Pipeline {run_status}</ac:parameter>
      <ac:rich-text-body>
        <table style="width:100%">
          <tr><th style="width:15%">Date</th><td style="width:35%">{run_date}</td><th style="width:15%">Time (UTC)</th><td style="width:35%">{run_ts}</td></tr>
          <tr><th>Pod</th><td>{pod_name}</td><th>Iteration</th><td>{iteration}</td></tr>
          <tr><th>Manifest</th><td colspan="3"><code>{manifest_name}</code></td></tr>
          <tr><th>Pod Status</th><td colspan="3">{pods_status}</td></tr>
        </table>
      </ac:rich-text-body>
    </ac:structured-macro>'''
    if run_status != 'SUCCESS' and error_step:
        content += f'''
        <ac:structured-macro ac:name="warning" ac:schema-version="1">
          <ac:rich-text-body>
            <p><strong>Failed Step:</strong> <code>{error_step}</code></p>
            <p><strong>Error:</strong></p>
            <ac:structured-macro ac:name="code" ac:schema-version="1">
              <ac:plain-text-body><![CDATA[{error_message}]]></ac:plain-text-body>
            </ac:structured-macro>
          </ac:rich-text-body>
        </ac:structured-macro>'''
    content += f'''
    <h3>Stream Processing</h3>
    <ac:structured-macro ac:name="code" ac:schema-version="1">
      <ac:parameter ac:name="language">text</ac:parameter>
      <ac:parameter ac:name="title">Stream Results</ac:parameter>
      <ac:plain-text-body><![CDATA[{stream_result or 'N/A'}]]></ac:plain-text-body>
    </ac:structured-macro>
    <h3>Export Summary</h3>
    <ac:structured-macro ac:name="code" ac:schema-version="1">
      <ac:parameter ac:name="language">text</ac:parameter>
      <ac:parameter ac:name="title">Export Details</ac:parameter>
      <ac:plain-text-body><![CDATA[{export_summary or 'N/A'}]]></ac:plain-text-body>
    </ac:structured-macro>
    <h3>Debug Log</h3>
    <ac:structured-macro ac:name="expand" ac:schema-version="1">
      <ac:parameter ac:name="title">Click to expand full debug log</ac:parameter>
      <ac:rich-text-body>
        <ac:structured-macro ac:name="code" ac:schema-version="1">
          <ac:parameter ac:name="language">text</ac:parameter>
          <ac:parameter ac:name="title">Debug Log</ac:parameter>
          <ac:parameter ac:name="collapse">true</ac:parameter>
          <ac:plain-text-body><![CDATA[{debug_log or 'No debug log available'}]]></ac:plain-text-body>
        </ac:structured-macro>
      </ac:rich-text-body>
    </ac:structured-macro>'''

    html = f'''<ac:layout>
      <ac:layout-section ac:type="single">
        <ac:layout-cell>{content}</ac:layout-cell>
      </ac:layout-section>
    </ac:layout>'''
    return html

def publish(pod_name, run_status, run_date, run_ts, iteration, stream_result,
            export_summary, manifest_name, pods_status, debug_log, error_step, error_message):
    try:
        session = get_session()
        now = datetime.datetime.utcnow()
        year_str = str(now.year)
        month_str = now.strftime('%B')
        year_title = f'CF {year_str}'
        month_title = f'CF {year_str} - {month_str}'
        pod_title = f'CF {year_str} - {month_str} - {pod_name}'
        page_title = f'{pod_name} - {run_date} Run #{iteration} - {run_status}'
        year_id, err = find_or_create(session, PARENT_PAGE_ID, year_title)
        if not year_id:
            return f'ERROR: Year page: {err}'
        month_id, err = find_or_create(session, year_id, month_title)
        if not month_id:
            return f'ERROR: Month page: {err}'
        pod_id, err = find_or_create(session, month_id, pod_title)
        if not pod_id:
            return f'ERROR: Pod page: {err}'
        body_html = build_html(pod_name, run_status, run_date, run_ts, iteration,
                               stream_result, export_summary, manifest_name, pods_status,
                               debug_log, error_step, error_message)
        resp = create_page(session, pod_id, page_title, body_html)
        if resp.status_code in (200, 201):
            page_data = resp.json()
            page_id = page_data['id']
            set_full_width(session, page_id)
            page_url = f"https://intacct.atlassian.net/wiki{page_data['_links']['webui']}"
            return f'OK|{page_url}'
        else:
            return f'ERROR: {resp.status_code} - {resp.text[:500]}'
    except Exception as e:
        return f'EXCEPTION: {str(e)[:500]}'
$$;

-- 7e. Pipeline wrapper with Slack notification + Confluence logging
CREATE OR REPLACE PROCEDURE cf_run_pipeline_with_notification()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_stream_result STRING;
    v_export_result STRING;
    v_slack_message STRING;
    v_slack_response STRING;
    v_confluence_response STRING;
    v_confluence_url STRING DEFAULT '';
    v_status STRING DEFAULT 'SUCCESS';
    v_failed_step STRING DEFAULT '';
    v_error_message STRING DEFAULT '';
    v_run_ts STRING DEFAULT TO_VARCHAR(CURRENT_TIMESTAMP(), 'YYYY-MM-DD HH24:MI:SS');
    v_run_date STRING DEFAULT TO_VARCHAR(CURRENT_DATE(), 'YYYY-MM-DD');
    v_pod_name STRING;
    v_region STRING;
    v_export_summary STRING DEFAULT '';
    v_debug_log STRING DEFAULT '';
    v_all_pods_complete STRING DEFAULT '';
    v_manifest STRING DEFAULT '';
    v_iteration STRING DEFAULT '';
    v_sep STRING DEFAULT '================================';
BEGIN
    SELECT pod_name, region INTO v_pod_name, v_region FROM conf_pod LIMIT 1;

    BEGIN
        CALL cf_process_stream_changes() INTO v_stream_result;
    EXCEPTION
        WHEN OTHER THEN
            v_status := 'FAILED';
            v_failed_step := 'cf_process_stream_changes';
            v_error_message := SQLERRM;
    END;

    IF (v_status = 'SUCCESS') THEN
        BEGIN
            CALL cf_export_to_s3() INTO v_export_result;
            IF (v_export_result LIKE '%--- DEBUG LOG ---%') THEN
                v_export_summary := TRIM(SPLIT_PART(v_export_result, '--- DEBUG LOG ---', 1));
                v_debug_log := TRIM(SPLIT_PART(v_export_result, '--- DEBUG LOG ---', 2));
            ELSE
                v_export_summary := v_export_result;
            END IF;
            IF (v_export_result LIKE '%All pods complete: true%') THEN
                v_all_pods_complete := 'All pods complete';
            ELSE
                v_all_pods_complete := 'Waiting for other pods';
            END IF;
            IF (v_export_result LIKE '%Manifest:%') THEN
                v_manifest := TRIM(SPLIT_PART(SPLIT_PART(v_export_result, 'Manifest: ', 2), ' |', 1));
            END IF;
        EXCEPTION
            WHEN OTHER THEN
                v_status := 'FAILED';
                v_failed_step := 'cf_export_to_s3';
                v_error_message := SQLERRM;
        END;
    END IF;

    SELECT COALESCE(MAX(iteration), 0) INTO v_iteration
    FROM export_manifest WHERE date = CURRENT_DATE() AND pod_name = :v_pod_name AND feature = 'cf';

    SELECT publish_to_confluence(
        :v_pod_name, :v_status, :v_run_date, :v_run_ts,
        TO_VARCHAR(:v_iteration),
        :v_stream_result, :v_export_summary, :v_manifest,
        :v_all_pods_complete, :v_debug_log,
        :v_failed_step, :v_error_message
    ) INTO v_confluence_response;

    IF (v_confluence_response LIKE 'OK|%') THEN
        v_confluence_url := SUBSTR(v_confluence_response, 4);
    END IF;

    IF (v_status = 'SUCCESS') THEN
        v_slack_message := v_sep || '\n' ||
            ':white_check_mark: *CF Data Export Pipeline -- SUCCESS*\n' ||
            v_sep || '\n' ||
            ':calendar: *Date:* ' || v_run_date || '  |  :clock3: ' || v_run_ts || ' UTC\n' ||
            ':label: *Pod:* ' || v_pod_name || '  |  *Region:* ' || v_region || '\n\n' ||
            ':inbox_tray: *Stream Processing:*\n' ||
            '```' || v_stream_result || '```\n' ||
            ':outbox_tray: *S3 Export:*\n' ||
            '>  Manifest: `' || v_manifest || '`\n' ||
            '>  :checkered_flag: ' || v_all_pods_complete || '\n';
    ELSE
        v_slack_message := v_sep || '\n' ||
            ':x: *CF Data Export Pipeline -- FAILED*\n' ||
            v_sep || '\n' ||
            ':calendar: *Date:* ' || v_run_date || '  |  :clock3: ' || v_run_ts || ' UTC\n' ||
            ':label: *Pod:* ' || v_pod_name || '  |  *Region:* ' || v_region || '\n\n' ||
            ':boom: *Failed Step:* `' || v_failed_step || '`\n' ||
            ':page_with_curl: *Error:*\n```' || v_error_message || '```\n';
        IF (v_failed_step = 'cf_export_to_s3') THEN
            v_slack_message := v_slack_message ||
                '\n:inbox_tray: *Stream Processing:* Completed successfully\n';
        ELSE
            v_slack_message := v_slack_message ||
                '\n:warning: Export step was skipped due to upstream failure.\n';
        END IF;
    END IF;

    IF (v_confluence_url != '') THEN
        v_slack_message := v_slack_message || '\n:page_facing_up: *Full Log:* ' || v_confluence_url || '\n';
    ELSE
        v_slack_message := v_slack_message || '\n:warning: Confluence publish failed: ' || v_confluence_response || '\n';
    END IF;
    v_slack_message := v_slack_message || v_sep;

    SELECT send_slack_notification(:v_slack_message) INTO v_slack_response;

    RETURN v_status || ' | Slack: ' || v_slack_response || ' | Confluence: ' || v_confluence_response;
END;
$$;


-- ============================================================================
-- SECTION 8: INITIAL EXPORT PROCEDURE
-- ============================================================================

CREATE OR REPLACE PROCEDURE initial_export(
    p_feature VARCHAR,
    p_cnys ARRAY,
    p_viewnames ARRAY,
    p_create_done BOOLEAN,
    p_iteration NUMBER DEFAULT 1
)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_export_date DATE := CURRENT_DATE();
    v_export_date_iter VARCHAR;
    v_iteration_padded VARCHAR;
    v_pod_name VARCHAR;
    v_region VARCHAR;
    v_s3_stage VARCHAR;
    v_s3_feature_path VARCHAR;
    v_s3_export_path VARCHAR;
    v_manifest_file_prefix VARCHAR;
    v_final_manifest_name VARCHAR;
    v_viewname VARCHAR;
    v_export_name VARCHAR;
    v_cny VARCHAR;
    v_sql VARCHAR;
    v_file_path VARCHAR;
    v_result VARCHAR DEFAULT '';
    v_date_filter VARCHAR;
    v_cny_idx NUMBER;
    v_log VARCHAR DEFAULT '';
    v_row_count VARCHAR;
    v_whencreated_column VARCHAR;
    res RESULTSET;
    res_cnys RESULTSET;
BEGIN
    v_iteration_padded := LPAD(TO_VARCHAR(p_iteration), 6, '0');
    v_export_date_iter := TO_VARCHAR(v_export_date, 'YYYYMMDD') || v_iteration_padded;

    v_log := v_log || 'feature=' || p_feature || ' iteration=' || p_iteration || ' date_iter=' || v_export_date_iter || '\n';

    SELECT pod_name, region, s3_stage
    INTO v_pod_name, v_region, v_s3_stage
    FROM conf_pod WHERE is_active = TRUE LIMIT 1;

    v_log := v_log || 'pod=' || v_pod_name || ' region=' || v_region || ' stage=' || v_s3_stage || '\n';

    SELECT s3_feature_path, s3_export_path, manifest_file_prefix
    INTO v_s3_feature_path, v_s3_export_path, v_manifest_file_prefix
    FROM conf_feature WHERE feature = :p_feature;

    v_log := v_log || 'feature_path=' || v_s3_feature_path || ' export_path=' || v_s3_export_path || '\n';

    res := (
        SELECT av.viewname, cs.whencreated_column
        FROM conf_api_views av
        LEFT JOIN conf_streams cs ON cs.feature = av.feature AND cs.tablename = av.tablename
        WHERE av.feature = :p_feature
          AND (:p_viewnames IS NULL OR ARRAY_SIZE(:p_viewnames) = 0
               OR av.viewname IN (SELECT value::VARCHAR FROM TABLE(FLATTEN(input => :p_viewnames))))
    );
    FOR view_rec IN res DO
        v_viewname := view_rec.viewname;
        v_export_name := UPPER(v_viewname);
        v_whencreated_column := view_rec.whencreated_column;

        -- Skip date filtering if whencreated_column is null for this table
        IF (v_whencreated_column IS NOT NULL) THEN
            v_date_filter := 'DATE_TRUNC(''year'', DATEADD(year, -2, CURRENT_DATE()))';
        ELSE
            v_date_filter := NULL;
        END IF;

        IF (:p_cnys IS NOT NULL AND ARRAY_SIZE(:p_cnys) > 0) THEN
            v_cny_idx := 0;
            WHILE (v_cny_idx < ARRAY_SIZE(:p_cnys)) DO
                v_cny := :p_cnys[v_cny_idx]::VARCHAR;
                v_file_path := v_s3_feature_path || '/' || v_s3_export_path || '/' || v_cny || '/' || v_export_name || '_UPSERT_' || v_export_date_iter || '_';
                CALL initial_export_copy(:v_s3_stage, :v_file_path, :v_viewname, :v_cny, :v_date_filter) INTO v_row_count;
                v_log := v_log || 'COPY view=' || v_viewname || ' cny=' || v_cny || ' rows=' || v_row_count || ' path=' || v_file_path || '\n';
                v_cny_idx := v_cny_idx + 1;
            END WHILE;
        ELSE
            IF (v_date_filter IS NOT NULL) THEN
                v_sql := 'SELECT DISTINCT cnyNumber FROM ' || v_viewname ||
                         ' WHERE COALESCE(audit_createddatetime, audit_modifieddatetime) >= ' || v_date_filter;
            ELSE
                v_sql := 'SELECT DISTINCT cnyNumber FROM ' || v_viewname;
            END IF;
            v_log := v_log || 'EXEC: ' || v_sql || '\n';
            res_cnys := (EXECUTE IMMEDIATE :v_sql);
            FOR cny_rec IN res_cnys DO
                v_cny := cny_rec.cnyNumber;
                v_file_path := v_s3_feature_path || '/' || v_s3_export_path || '/' || v_cny || '/' || v_export_name || '_UPSERT_' || v_export_date_iter || '_';
                CALL initial_export_copy(:v_s3_stage, :v_file_path, :v_viewname, :v_cny, :v_date_filter) INTO v_row_count;
                v_log := v_log || 'COPY view=' || v_viewname || ' cny=' || v_cny || ' rows=' || v_row_count || ' path=' || v_file_path || '\n';
            END FOR;
        END IF;

        v_result := v_result || IFF(v_result != '', ', ', '') || v_viewname;
    END FOR;

    IF (:p_create_done) THEN
        v_final_manifest_name := v_manifest_file_prefix || '_ready_' || TO_VARCHAR(v_export_date, 'YYYYMMDD') || v_iteration_padded || '.done';

        v_sql := 'COPY INTO @' || v_s3_stage || '/' || v_s3_feature_path || '/' || v_final_manifest_name || ' ' ||
            'FROM (SELECT OBJECT_CONSTRUCT(' ||
            '''export_date'', ''' || v_export_date || ''',' ||
            '''region'', ''' || v_region || ''',' ||
            '''status'', ''COMPLETE'',' ||
            '''created_at'', CURRENT_TIMESTAMP()' ||
            ')) FILE_FORMAT = (TYPE = JSON COMPRESSION = NONE) SINGLE = TRUE OVERWRITE = FALSE';
        EXECUTE IMMEDIATE v_sql;
        v_log := v_log || 'DONE file: ' || v_final_manifest_name || '\n';
    END IF;

    RETURN v_log || '[' || p_feature || '] initial_export | Exported: ' || v_result;
END;
$$;

CREATE OR REPLACE PROCEDURE initial_export_copy(
    p_s3_stage VARCHAR,
    p_file_path VARCHAR,
    p_viewname VARCHAR,
    p_cny VARCHAR,
    p_date_filter VARCHAR
)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
    v_sql VARCHAR;
    v_rows_unloaded NUMBER DEFAULT 0;
    res RESULTSET;
BEGIN
    v_sql := 'COPY INTO @' || p_s3_stage || '/' || p_file_path || ' ' ||
             'FROM (SELECT v.* FROM ' || p_viewname || ' v ' ||
             'WHERE v.cnyNumber = ''' || p_cny || '''';
    IF (p_date_filter IS NOT NULL) THEN
        v_sql := v_sql || ' AND COALESCE(v.audit_createddatetime, v.audit_modifieddatetime) >= ' || p_date_filter;
    END IF;
    v_sql := v_sql || ') ' ||
             'MAX_FILE_SIZE = 268435456 ' ||
             'INCLUDE_QUERY_ID = FALSE ' ||
             'HEADER = TRUE';
    res := (EXECUTE IMMEDIATE :v_sql);
    FOR rec IN res DO
        v_rows_unloaded := v_rows_unloaded + rec."rows_unloaded";
    END FOR;

    RETURN v_rows_unloaded::VARCHAR;
END;
$$;
