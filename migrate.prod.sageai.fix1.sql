-- Streams have been suspended for a few days.  Let's just recreate them all.
CALL create_views_and_streams('cf');

-- Procedure export_data has been updated to:
-- - Have 60 minutes time out
-- - Create single parquet file per company-object combination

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
    v_timeout_minutes NUMBER := 120;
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

-- Resume task
ALTER TASK cf_run_pipeline_with_notification_task RESUME;

