-- POD6 Revert views to match with other production PODs -- fixing order of columns for AR Invoice


------ CONTENT OF accounts_receivable_invoice


CREATE OR REPLACE SECURE VIEW ACCOUNTS_RECEIVABLE_INVOICE
 COMMENT =  "Version=5d46b435-b116-4379-9a89-9ca3a2b867f9 "
 AS SELECT

-- 	end custom fields
accounts_receivable_invoice.cny_ AS cnyNumber,
accounts_receivable_invoice.description AS description ,
accounts_receivable_invoice.whendiscount AS discountcutoffdate ,
accounts_receivable_invoice.description2 AS documentid ,
accounts_receivable_invoice.whendue AS duedate ,
accounts_receivable_invoice.record_ AS id ,
accounts_receivable_invoice.record_ AS key ,
accounts_receivable_invoice.whencreated AS invoicedate ,
accounts_receivable_invoice.recordid AS invoicenumber ,
accounts_receivable_invoice.systemgenerated AS issystemgenerateddocument ,
accounts_receivable_invoice.modulekey AS modulekey ,
accounts_receivable_invoice.recordtype AS recordtype ,
accounts_receivable_invoice.docnumber AS referencenumber ,
accounts_receivable_invoice.totalentered AS totalbaseamount ,
accounts_receivable_invoice.totaldue AS totalbaseamountdue ,
accounts_receivable_invoice.trx_totalentered AS totaltxnamount ,
accounts_receivable_invoice.trx_totaldue AS totaltxnamountdue ,
accounts_receivable_invoice.createdby AS audit_createdby ,
accounts_receivable_invoice.auwhencreated AS audit_createddatetime ,
accounts_receivable_invoice.modifiedby AS audit_modifiedby ,
accounts_receivable_invoice.whenmodified AS audit_modifieddatetime ,
accounts_receivable_invoice.billtopaytokey AS contactspayto_key ,
accounts_receivable_invoice.shiptoreturntokey AS contactsreturnto_key ,
accounts_receivable_invoice.basecurr AS currency_basecurrency ,
accounts_receivable_invoice.currency AS currency_txncurrency ,
accounts_receivable_invoice.whenpaid AS paymentinformation_fullypaiddate ,
accounts_receivable_invoice.totalpaid AS paymentinformation_totalbaseamountpaid ,
accounts_receivable_invoice.totalselected AS paymentinformation_totalbaseamountselectedforpayment ,
accounts_receivable_invoice.trx_totalpaid AS paymentinformation_totaltxnamountpaid ,
accounts_receivable_invoice.trx_totalselected AS paymentinformation_totaltxnamountselectedforpayment ,
accounts_receivable_invoice.schopkey AS recurringschedule_key ,
accounts_receivable_invoice.billbacktemplatekey AS billbacktemplate_key ,
customer.totaldue AS customer_customerdue ,
customer.customerid AS customer_id ,
accounts_receivable_invoice.custmessageid AS customermessage_id ,
accounts_receivable_invoice.locationkey AS entity_key ,
accounts_receivable_invoice.prbatchkey AS invoicesummary_key ,
accounts_receivable_invoice.termkey AS term_key,
CASE
    WHEN accounts_receivable_invoice.STATE = 'V' THEN 'Reversal'
    WHEN accounts_receivable_invoice.STATE = 'D' THEN 'Draft'
    WHEN accounts_receivable_invoice.TRX_TOTALENTERED = 0 THEN 'No Value'
    WHEN accounts_receivable_invoice.TRX_TOTALSELECTED = 0
         AND accounts_receivable_invoice.TRX_TOTALPAID = 0 THEN 'Posted'
    WHEN accounts_receivable_invoice.TRX_TOTALDUE = 0 THEN 'Paid'
    WHEN accounts_receivable_invoice.TRX_TOTALSELECTED != 0 THEN 'Selected'
    WHEN accounts_receivable_invoice.TRX_TOTALPAID != 0 THEN 'Partially Paid'
    ELSE accounts_receivable_invoice.STATE
END AS state

FROM  SIF_SAGE_VIEWS.V_SA_prrecord  accounts_receivable_invoice

LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_createdbyuser ON audit_createdbyuser.cny_ = accounts_receivable_invoice.cny_ and audit_createdbyuser.record_ = accounts_receivable_invoice.createdby
LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_modifiedbyuser ON audit_modifiedbyuser.cny_ = accounts_receivable_invoice.cny_ and audit_modifiedbyuser.record_ = accounts_receivable_invoice.modifiedby
LEFT JOIN SIF_SAGE_VIEWS.V_SA_PRBATCH batch ON batch.cny_ = accounts_receivable_invoice.cny_ and batch.record_ = accounts_receivable_invoice.prbatchkey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_CUSTOMER customer ON customer.cny_ = accounts_receivable_invoice.cny_ and customer.record_ = accounts_receivable_invoice.customerkey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_CONTACT billto ON billto.cny_ = accounts_receivable_invoice.cny_ and billto.record_ = accounts_receivable_invoice.billtopaytokey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_CONTACT shipto ON shipto.cny_ = accounts_receivable_invoice.cny_ and shipto.record_ = accounts_receivable_invoice.shiptoreturntokey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_TAXSOLUTION taxsolution ON taxsolution.cny_ = accounts_receivable_invoice.cny_ and taxsolution.record_ = accounts_receivable_invoice.taxsolutionkey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_EXCHANGERATEINFO exchangerateinfo ON exchangerateinfo.cny_ = accounts_receivable_invoice.cny_ and exchangerateinfo.recordkey = accounts_receivable_invoice.record_
LEFT JOIN SIF_SAGE_VIEWS.V_SA_LOCATION melocation ON melocation.cny_ = accounts_receivable_invoice.cny_ and melocation.record_ = accounts_receivable_invoice.locationkey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_TERM term ON term.cny_ = accounts_receivable_invoice.cny_ and term.record_ = accounts_receivable_invoice.termkey

WHERE accounts_receivable_invoice.RECORDTYPE = 'ri'
;

