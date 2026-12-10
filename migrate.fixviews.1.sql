-- POD6 Revert views to match with other production PODs


------ CONTENT OF accounts_payable_bill   


CREATE OR REPLACE SECURE VIEW ACCOUNTS_PAYABLE_BILL
 COMMENT =  "Version=5d46b435-b116-4379-9a89-9ca3a2b867f9 "
 AS
SELECT

    --  end custom fields
    accounts_payable_bill.cny_ AS cnyNumber,
    accounts_payable_bill.recordid AS billnumber ,
    accounts_payable_bill.whencreated AS createddate ,
    accounts_payable_bill.description AS description ,
    accounts_payable_bill.whendiscount AS discountcutoffdate ,
    accounts_payable_bill.whendue AS duedate ,
    accounts_payable_bill.record_ AS id ,
    accounts_payable_bill.record_ AS key ,
    accounts_payable_bill.onhold AS isonhold ,
    accounts_payable_bill.systemgenerated AS issystemgenerated ,
    accounts_payable_bill.inclusivetax AS istaxinclusive ,
    accounts_payable_bill.paymentpriority AS paymentpriority ,
    accounts_payable_bill.recpaymentdate AS recommendedpaymentdate ,
    accounts_payable_bill.recordtype AS recordtype ,
    accounts_payable_bill.docnumber AS referencenumber ,
    accounts_payable_bill.modulekey AS sourcemodule ,
    accounts_payable_bill.state AS rawstate ,
    accounts_payable_bill.totalentered AS totalbaseamount ,
    accounts_payable_bill.totaldue AS totalbaseamountdue ,
    accounts_payable_bill.trx_totalentered AS totaltxnamount ,
    accounts_payable_bill.trx_totaldue AS totaltxnamountdue ,
    accounts_payable_bill.createdby AS audit_createdby ,
    accounts_payable_bill.modifiedby AS audit_modifiedby ,
    audit_createdByUser.loginid                        AS audit_createdByUser_id,
    audit_modifiedByUser.loginid                       AS audit_modifiedByUser_id,
    accounts_payable_bill.auwhencreated AS audit_createddatetime ,
    accounts_payable_bill.whenmodified AS audit_modifieddatetime ,
    accounts_payable_bill.basecurr AS currency_basecurrency ,
    accounts_payable_bill.currency AS currency_txncurrency ,
    accounts_payable_bill.whenpaid AS paymentinformation_fullypaiddate ,
    accounts_payable_bill.totalpaid AS paymentinformation_totalbaseamountpaid ,
    accounts_payable_bill.totalselected AS paymentinformation_totalbaseamountselectedforpayment ,
    accounts_payable_bill.trx_totalpaid AS paymentinformation_totaltxnamountpaid ,
    accounts_payable_bill.trx_totalselected AS paymentinformation_totaltxnamountselectedforpayment ,
    accounts_payable_bill.retainagepercentage AS retainage_defaultpercentage ,
    accounts_payable_bill.totalretained AS retainage_totalbaseamountretained ,
    accounts_payable_bill.trx_totalreleased AS retainage_totaltxnamountreleased ,
    accounts_payable_bill.trx_totalretained AS retainage_totaltxnamountretained ,
    accounts_payable_bill.prbatchkey AS billsummary_id ,
    accounts_payable_bill.locationkey AS location_key ,
    accounts_payable_bill.description2 AS purchasing_id ,
    accounts_payable_bill.schopkey AS recurringschedule_id ,
    accounts_payable_bill.taxsolutionkey AS taxsolution_key ,
    accounts_payable_bill.termkey AS term_key ,
    accounts_payable_bill.vendorkey AS vendor_key ,
    vendor.totaldue AS vendor_vendordue,
    vendor.vendorid AS vendor_id,
    CASE
        WHEN accounts_payable_bill.STATE = 'V' THEN 'Reversal'
        WHEN accounts_payable_bill.STATE = 'D' THEN 'Draft'
        WHEN accounts_payable_bill.STATE = 'PA' THEN 'Partially Approved'
        WHEN accounts_payable_bill.STATE = 'S' THEN 'Submitted'
        WHEN accounts_payable_bill.STATE = 'U' THEN 'Declined'
        WHEN accounts_payable_bill.TRX_TOTALENTERED = 0 THEN 'No Value'
        WHEN accounts_payable_bill.TRX_TOTALSELECTED = 0
             AND accounts_payable_bill.TRX_TOTALPAID = 0 THEN 'Posted'
        WHEN accounts_payable_bill.TRX_TOTALDUE = 0 THEN 'Paid'
        WHEN accounts_payable_bill.TRX_TOTALSELECTED != 0 THEN 'Selected'
        WHEN accounts_payable_bill.TRX_TOTALPAID != 0 THEN 'Partially Paid'
        ELSE accounts_payable_bill.STATE
    END AS state
FROM  SIF_SAGE_VIEWS.V_SA_prrecord  accounts_payable_bill

LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_createdbyuser ON audit_createdbyuser.cny_ = accounts_payable_bill.cny_ and audit_createdbyuser.record_ = accounts_payable_bill.createdby
LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_modifiedbyuser ON audit_modifiedbyuser.cny_ = accounts_payable_bill.cny_ and audit_modifiedbyuser.record_ = accounts_payable_bill.modifiedby
-- LEFT JOIN SIF_SAGE_VIEWS.V_SA_TAXSOLUTION taxsolution ON taxsolution.cny_ = accounts_payable_bill.cny_ and taxsolution.record_ = accounts_payable_bill.taxsolutionkey
-- LEFT JOIN SIF_SAGE_VIEWS.V_SA_TERM term ON term.cny_ = accounts_payable_bill.cny_ and term.record_ = accounts_payable_bill.termkey
LEFT JOIN SIF_SAGE_VIEWS.V_SA_vendor vendor ON vendor.cny_ = accounts_payable_bill.cny_ and vendor.record_ = accounts_payable_bill.vendorkey
-- LEFT JOIN SIF_SAGE_VIEWS.V_SA_LOCATION melocation ON melocation.cny_ = accounts_payable_bill.cny_ and melocation.record_ = accounts_payable_bill.locationkey
-- LEFT JOIN SIF_SAGE_VIEWS.V_SA_PRBATCH batch ON batch.cny_ = accounts_payable_bill.cny_ and batch.record_ = accounts_payable_bill.prbatchkey
-- LEFT JOIN SIF_SAGE_VIEWS.V_SA_EXCHANGERATEINFO exchangerateinfo ON exchangerateinfo.cny_ = accounts_payable_bill.cny_ and exchangerateinfo.recordkey = accounts_payable_bill.record_

WHERE accounts_payable_bill.recordtype = 'pi'

;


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
accounts_receivable_invoice.customerkey AS customer_key ,
customer.customerid AS customer_id ,
customer.totaldue AS customer_customerdue ,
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


------ CONTENT OF accounts_receivable_term


CREATE OR REPLACE SECURE VIEW ACCOUNTS_RECEIVABLE_TERM
 COMMENT =  "Version=5d46b435-b116-4379-9a89-9ca3a2b867f9 "
 AS SELECT

-- 	end custom fields
accounts_receivable_term.cny_ AS cnyNumber,
accounts_receivable_term.description AS description ,
accounts_receivable_term.name AS id ,
accounts_receivable_term.record_ AS key ,
accounts_receivable_term.status AS status ,
accounts_receivable_term.createdby AS audit_createdby ,
accounts_receivable_term.whencreated AS audit_createddatetime ,
accounts_receivable_term.modifiedby AS audit_modifiedby ,
accounts_receivable_term.whenmodified AS audit_modifieddatetime ,
accounts_receivable_term.discamount AS discount_amount ,
accounts_receivable_term.disccalcon AS discount_calculation ,
accounts_receivable_term.discdate AS discount_days ,
accounts_receivable_term.discfrom AS discount_from ,
accounts_receivable_term.discfudgedays AS discount_gracedays ,
accounts_receivable_term.discpercamn AS discount_unit ,
accounts_receivable_term.duedate AS due_days ,
accounts_receivable_term.duefrom AS due_from ,
accounts_receivable_term.penamount AS penalty_amount ,
accounts_receivable_term.pen_types AS penalty_cycle ,
accounts_receivable_term.penfudgedays AS penalty_gracedays ,
accounts_receivable_term.penpercamn AS penalty_unit
FROM  SIF_SAGE_VIEWS.V_SA_arterm  accounts_receivable_term

LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_createdbyuser ON audit_createdbyuser.cny_ = accounts_receivable_term.cny_ and audit_createdbyuser.record_ = accounts_receivable_term.createdby
LEFT JOIN SIF_SAGE_VIEWS.V_SA_userinfo audit_modifiedbyuser ON audit_modifiedbyuser.cny_ = accounts_receivable_term.cny_ and audit_modifiedbyuser.record_ = accounts_receivable_term.modifiedby

;
