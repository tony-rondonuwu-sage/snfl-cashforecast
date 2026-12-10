-- Clear the whencreated_column for the master tables.  Then run the initial export.

update conf_streams set whencreated_column = null where tablename in ('customer', 'vendor', 'term', 'location');

BEGIN
    LET valid_cnys ARRAY := (
        SELECT ARRAY_AGG(cp.cny_::VARCHAR)
        FROM ICRW_SCHEMA.companypref cp
        WHERE cp.property = 'ENABLECASHFLOW'
          AND cp.cny_ IN (701000252266,177849,101000000010999,101000000013090,205189,40401000258080,101000000005322,101000000031363,50401000273208,50401000282750,101000043960,50491000301131,101000000007214,201000198548,401000210595,10501000274166,10401000274594)
    );

    IF (ARRAY_SIZE(:valid_cnys) > 0) THEN
        LET result VARCHAR;
CALL initial_export(
            'cf',
            :valid_cnys,
            ARRAY_CONSTRUCT('accounts_receivable_customer','accounts_payable_vendor','accounts_receivable_term','accounts_payable_term','company_config_location'),
            FALSE,
            22
        ) INTO :result;
RETURN :result;
ELSE
        RETURN 'No valid CNYs found with ENABLECASHFLOW = T. Skipping export.';
END IF;
END;
