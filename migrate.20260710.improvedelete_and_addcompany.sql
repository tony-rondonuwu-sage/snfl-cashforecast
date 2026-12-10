-- RUN IN CASH_FORECASTING_VIEWS SCHEMA
---------------------------------------


-- CREATE THE COMPANY VIEW

CREATE OR REPLACE SECURE VIEW COMPANY_CONFIG_COMPANY_PREFERENCE
 COMMENT =  "Version=5d46b435-b116-4379-9a89-9ca3a2b867f9 "
 AS SELECT

company_config_company_preference.record_ AS cnyNumber,
company_config_company_preference.record_ AS key,
company_config_company_preference.title AS id,
company_config_company_preference.contractcustomerid AS contractcustomerid,
company_config_company_preference.name AS name,
company_config_company_preference.legalname AS legalname,
company_config_company_preference.taxid AS taxid,
company_config_company_preference.siret AS internationaltaxid,

-- legalAddress
company_config_company_preference.legaladdress1 AS legaladdress_addressline1,
company_config_company_preference.legaladdress2 AS legaladdress_addressline2,
company_config_company_preference.legaladdress3 AS legaladdress_addressline3,
company_config_company_preference.legalcity AS legaladdress_city,
company_config_company_preference.legalstate AS legaladdress_stateorregion,
company_config_company_preference.legalzipcode AS legaladdress_postcode,
company_config_company_preference.legalcountry AS legaladdress_country,

-- companyAddress
company_config_company_preference.address1 AS companyaddress_addressline1,
company_config_company_preference.address2 AS companyaddress_addressline2,
company_config_company_preference.address3 AS companyaddress_addressline3,
company_config_company_preference.city AS companyaddress_city,
company_config_company_preference.country AS companyaddress_country,
company_config_company_preference.state AS companyaddress_stateorregion,
company_config_company_preference.zipcode AS companyaddress_postcode,

-- administrativeContact
company_config_company_preference.admin_user_key AS administrativecontact_adminuser_key,
adminuser.loginid AS administrativecontact_adminuser_id,
company_config_company_preference.contactname AS administrativecontact_name,
company_config_company_preference.contactphone AS administrativecontact_phone,
company_config_company_preference.contactemail AS administrativecontact_email,
company_config_company_preference.fax AS administrativecontact_fax,

-- branding (only the file name is available; no LOGODATA column on V_SA_COMPANY)
company_config_company_preference.logo AS branding_companylogo_filename,
company_config_company_preference.addresscountrydefault AS defaultcountryforaddresses,

-- audit
company_config_company_preference.created AS audit_createddatetime,
company_config_company_preference.created AS audit_modifieddatetime


FROM SIF_SAGE_VIEWS.V_SA_COMPANY company_config_company_preference

LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo adminuser ON adminuser.cny_ = company_config_company_preference.record_ AND adminuser.record_ = company_config_company_preference.admin_user_key

;


-- ADD COMPANY CONFIGS

MERGE INTO conf_streams AS target
USING (
    SELECT * FROM VALUES
        ('cf', 'company', NULL, NULL, NULL, NULL)
    AS src (feature, tablename, extra_source_columns, extra_target_columns, extra_filter_to_records, whencreated_column)
) AS source
ON target.feature = source.feature AND target.tablename = source.tablename
WHEN NOT MATCHED THEN
    INSERT (feature, tablename, extra_source_columns, extra_target_columns, extra_filter_to_records, whencreated_column)
    VALUES (source.feature, source.tablename, source.extra_source_columns, source.extra_target_columns, source.extra_filter_to_records, source.whencreated_column);

MERGE INTO conf_api_views AS target
USING (
    SELECT * FROM VALUES
        ('cf', 'company_config_company_preference', 'company', NULL)
    AS src (feature, viewname, tablename, extra_filter)
) AS source
ON target.feature = source.feature AND target.viewname = source.viewname
WHEN NOT MATCHED THEN
    INSERT (feature, viewname, tablename, extra_filter)
    VALUES (source.feature, source.viewname, source.tablename, source.extra_filter);


-- CREATE THE COMPANY VIEW AND STREAM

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

CALL create_views_and_streams('cf', 'company');


-- UPDATE THE PROCEDURES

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



-- FINALLY EXPORT COMPANY PREFS FOR ALL ENABLED COMPANIES

CALL initial_export(
    'cf',
    NULL,
    ARRAY_CONSTRUCT('company_config_company_preference'),
    FALSE,
    20
);

