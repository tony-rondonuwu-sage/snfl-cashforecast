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
        v_stream_name := p_feature || '_enabled_st_' || v_tablename;
        
        v_extra_col := CASE WHEN rec.extra_target_columns IS NOT NULL THEN ', ' || rec.extra_target_columns ELSE '' END;
        v_extra_val := CASE WHEN rec.extra_source_columns IS NOT NULL THEN ', m1.' || rec.extra_source_columns ELSE '' END;
        v_extra_filter := CASE WHEN rec.extra_filter_to_records IS NOT NULL THEN ' AND m1.' || rec.extra_filter_to_records ELSE '' END;
        v_whencreated_column := rec.whencreated_column;
        v_whencreated_filter := CASE WHEN v_whencreated_column IS NOT NULL THEN ' AND COALESCE(m1.' || v_whencreated_column || ', m1.whenmodified) >= DATE_TRUNC(''year'', DATEADD(year, -2, CURRENT_DATE()))' ELSE '' END;
        
        BEGIN TRANSACTION;
        
        EXECUTE IMMEDIATE 
            'INSERT INTO ' || v_upsert_table || ' (cny_, record_, tablename' || v_extra_col || ', operation_type) ' ||
            'SELECT m1.cny_, m1.record_, ''' || v_tablename || '''' || v_extra_val || ', ' ||
            'CASE WHEN m1.METADATA$ISUPDATE = TRUE THEN ''U'' ELSE ''I'' END ' ||
            'FROM ' || v_stream_name || ' m1 WHERE m1.METADATA$ACTION = ''INSERT''' || v_extra_filter || v_whencreated_filter;
        v_upsert_count := SQLROWCOUNT;
        
        EXECUTE IMMEDIATE 
            'INSERT INTO ' || v_delete_table || ' (cny_, record_, tablename' || v_extra_col || ') ' ||
            'SELECT m1.cny_, m1.record_, ''' || v_tablename || '''' || v_extra_val || ' ' ||
            'FROM ' || v_stream_name || ' m1 WHERE m1.METADATA$ACTION = ''DELETE'' AND m1.METADATA$ISUPDATE = FALSE' || v_extra_filter;
        v_delete_count := SQLROWCOUNT;
        
        COMMIT;
        
        v_result := v_result || IFF(v_result != '', ', ', '') || UPPER(v_tablename) || '(' || v_upsert_count || ' upserts, ' || v_delete_count || ' deletes)';
    END FOR;
    
    RETURN 'Processed [' || p_feature || ']: ' || v_result;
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
    res RESULTSET;
    res_cnys RESULTSET;
BEGIN
    v_date_filter := 'DATE_TRUNC(''year'', DATEADD(year, -2, CURRENT_DATE()))';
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
        SELECT viewname
        FROM conf_api_views
        WHERE feature = :p_feature
          AND (:p_viewnames IS NULL OR ARRAY_SIZE(:p_viewnames) = 0
               OR viewname IN (SELECT value::VARCHAR FROM TABLE(FLATTEN(input => :p_viewnames))))
    );
    FOR view_rec IN res DO
        v_viewname := view_rec.viewname;
        v_export_name := UPPER(v_viewname);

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
            v_sql := 'SELECT DISTINCT cnyNumber FROM ' || v_viewname ||
                     ' WHERE COALESCE(audit_createddatetime, audit_modifieddatetime) >= ' || v_date_filter;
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
             'WHERE v.cnyNumber = ''' || p_cny || ''' ' ||
             'AND COALESCE(v.audit_createddatetime, v.audit_modifieddatetime) >= ' || p_date_filter || ') ' ||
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
