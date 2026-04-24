-- PLV REPORTING REQUEST COUNTS 26-11-2025 - based on TPRS v01-04-2026
SELECT requester_org_id AS org_id, COUNT(*) AS requested_count
FROM (
-- START OF BASE QUERY
-- Distinct allows us to remove duplicates where a request has multiple Loaned or CopyRequest status updates
SELECT DISTINCT ON (itx.id)
  -- First 3 columns not displayed in report
  -- Internal transaction ID - used for linking
  itx.id,
  -- Internal requester ID - used for linking
  itx.requester_request_id,
  -- Request status at time of the ILL transaction event - used for filtering
  itx.last_supplier_status,
  -- ILL Number / HRID - removing `norota` suffix if present:
  CASE WHEN right(requester_request_id, 7) = '~norota' THEN left(requester_request_id, -7) ELSE requester_request_id END AS trimmed_requester_request_id,
  -- Requester NUC - removing `ISIL:AU-` prefix if present:
  CASE WHEN left(requester_symbol, 8) = 'ISIL:AU-' THEN right(requester_symbol, -8) ELSE requester_symbol END AS trimmed_requester_symbol,
  -- Requester NUC / ISIL:
  itx.requester_symbol,
  -- Requester Org ID - casting to INTEGER; fall back to parent org ID
  CASE WHEN perc.organization_id IS NULL THEN CAST(perpc.organization_id AS INTEGER) ELSE CAST(perc.organization_id AS INTEGER) END AS requester_org_id,
  -- Requester Org Name:
  per.name AS requester_name,
  -- Supplier NUC / ISIL:
  sup.supplier_symbol,
  -- Supplier NUC - removing `ISIL:AU-` prefix if present:
  CASE WHEN left(sup.supplier_symbol, 8) = 'ISIL:AU-' THEN right(sup.supplier_symbol, -8) ELSE sup.supplier_symbol END AS trimmed_supplier_symbol,
  -- Supplier Org ID - casting to INTEGER; fall back to parent org ID
  CASE WHEN pesc.organization_id IS NULL THEN CAST(pespc.organization_id AS INTEGER) ELSE CAST(pesc.organization_id AS INTEGER) END AS supplier_org_id,
  -- Supplier Org Name:
  pes.name AS supplier_name,
  -- TO ADD: ISO ILL Number,
  -- Date Requested - converted from UTC to tenant timezone, default to Australia/NSW if no timezone set for tenant
  (itx.timestamp AT TIME ZONE 'UTC' ) AT TIME ZONE COALESCE(rtz.timezone, 'Australia/NSW') AS date_requested,
  -- Date shipped - converted from UTC to tenant timezone, default to Australia/NSW if no timezone set for tenant
  (ev.timestamp AT TIME ZONE 'UTC' ) AT TIME ZONE COALESCE(stz.timezone, 'Australia/NSW') AS date_shipped,
  -- Resource title:
  itd.bibinfo__title,
  -- Resource author:
  itd.bibinfo__author,
  -- Resource publisher:
  itd.pubinfo__publisher,
  -- Wishlist: Material type,
  -- Service Type - Copy/Loan:
  itd.serviceinfo__service_type,
  -- Service Level - replacing 'standard' with 'Core', NULL with 'Core', and first letter uppercase for consistency:
  CASE
      WHEN LOWER(NULLIF(itd.servicelevel__text, '')) = 'standard' THEN 'Core'
      WHEN NULLIF(itd.servicelevel__text, '') IS NULL THEN 'Core'
      ELSE INITCAP(itd.servicelevel__text)
  END AS servicelevel__text,
  -- Service tier: Reciprocal/Pay for Peer - determined by the presence of maxcosts:,
  CASE 
	WHEN COALESCE(CAST(itd.maxcosts__monetary_value AS DECIMAL(10,2)), 0.00) = 0.00 THEN 'Reciprocal'
    ELSE 'Pay for Peer'
  END AS servicetier,
  -- Final Cost based on tier and negotiated costs
  CASE 
    WHEN 
      -- Tier is Reciprocal
      COALESCE(CAST(itd.maxcosts__monetary_value AS DECIMAL(10,2)), 0.00) = 0.00 
    THEN 0.00
    WHEN 
      -- Tier is Pay for Peer
      COALESCE(CAST(evr.deliverycosts__monetary_value AS DECIMAL(10,2)), 0.00) > 0.00 
      OR COALESCE(CAST(evr.offeredcosts__monetary_value AS DECIMAL(10,2)), 0.00) > 0.00 
    THEN 
      GREATEST(
        COALESCE(CAST(evr.deliverycosts__monetary_value AS DECIMAL(10,2)), 0.00),
        COALESCE(CAST(evr.offeredcosts__monetary_value AS DECIMAL(10,2)), 0.00)
      )
    ELSE 
      -- Default to maxcosts if no negotiated costs are present
      COALESCE(CAST(itd.maxcosts__monetary_value AS DECIMAL(10,2)), 0.00)
  END AS cost_final,
  -- Original Cost a.k.a. maximum Cost - the original cost at time of request submission
  COALESCE(CAST(itd.maxcosts__monetary_value AS DECIMAL(10,2)), 0.00) AS cost_original,
  -- Direct (ReShare) supplier negotiated cost a.k.a. deliveryCosts
  COALESCE(CAST(evr.deliverycosts__monetary_value AS DECIMAL(10,2)), 0.00) AS cost_negotiated_direct,
  -- ISO (Alma etc.) supplier negotiated cost a.k.a. offeredCosts
  COALESCE(CAST(evr.offeredcosts__monetary_value AS DECIMAL(10,2)), 0.00) AS cost_negotiated_iso,
  -- Resource ANBD Record ID - remove trailing spaces and transform non-integer values to NULL:
  CASE
  	WHEN trim(itd.bibinfo__supplier_unique_record_id) ~ '^\d+$'
  	THEN CAST(trim(itd.bibinfo__supplier_unique_record_id) AS BIGINT)
  	ELSE NULL
	END AS bibinfo__supplier_unique_record_id
FROM
  -- pull in complete ill_transaction__ table. All others are current data (non "__") tables.
  crosslink.ill_transaction__ AS itx
  LEFT JOIN crosslink.ill_transaction__data AS itd ON itx.id = itd.__root__id
  LEFT JOIN crosslink.peer AS per ON itx.requester_id = per.id
  LEFT JOIN crosslink.located_supplier AS sup ON itx.id = sup.ill_transaction_id
  LEFT JOIN crosslink.peer AS pes ON sup.supplier_id = pes.id
  LEFT JOIN crosslink.event AS ev ON itx.id = ev.ill_transaction_id
  -- data joined as requester
  LEFT JOIN crosslink.peer__customdata AS perc ON itx.requester_id = perc.__root__id
  -- requester parent customdata
  LEFT JOIN crosslink.peer__customdata AS perpc ON perc.parent = perpc.id
  -- data joined as supplier
  LEFT JOIN crosslink.peer__customdata AS pesc ON sup.supplier_id = pesc.__root__id
  -- supplier parent customdata
  LEFT JOIN crosslink.peer__customdata AS pespc ON pesc.parent = pespc.id
  -- timezone joins - allows fallback to parent NUC TZ for branches
  LEFT JOIN trove_timezones.tenant_timezones AS rtz  ON perc.description  = rtz.tenant
  LEFT JOIN trove_timezones.tenant_timezones AS stz  ON pesc.description  = stz.tenant
  -- negotiated costs joins
  LEFT JOIN crosslink.event__results AS evr ON ev.id = evr.__root__id
WHERE
  -- remove testing/dummy tenants - allows NULL and erroneous values. Not reported on but at least visible in the raw output.   
  itx.requester_symbol IS DISTINCT FROM 'ISIL:AU-TESIX' AND
  itx.requester_symbol IS DISTINCT FROM 'ISIL:AU-TESOX' AND
  itx.supplier_symbol  IS DISTINCT FROM 'ISIL:AU-TESIX' AND
  itx.supplier_symbol  IS DISTINCT FROM 'ISIL:AU-TESOX' AND
  (
    trim(pesc.organization_id) !~ '^\d+$' OR
    CAST(trim(pesc.organization_id) AS BIGINT) IS DISTINCT FROM 999999
  ) AND
  (
    trim(perc.organization_id) !~ '^\d+$' OR
    CAST(trim(perc.organization_id) AS BIGINT) IS DISTINCT FROM 999999
  )
  -- request must have an attached supplier
  AND sup.supplier_status = 'selected'
  -- remove 'Filled Locally' requests
  AND sup.local_supplier = FALSE
  -- request must have the status of Loaned ('Shipped' status for Loans) or CopyCompleted ('Document Delivered' for Copies)
  AND (
    itx.last_supplier_status = 'Loaned'
    OR itx.last_supplier_status = 'CopyCompleted'
  	)
  -- remove Unfilled - MARKED FOR REVIEW/REMOVAL
  AND itx.last_supplier_status != 'Unfilled'
  -- entry point for supplier status - don't want to include status updates that come after Loaned/CopyCompleted in the request lifecycle. NULL can come from ISO libraries - MARKED FOR REVIEW/REMOVAL
  AND (
  	itx.prev_supplier_status = 'ExpectToSupply'
  	OR itx.prev_supplier_status = 'RequestReceived'
	  OR itx.prev_supplier_status = 'WillSupply'
	  OR itx.prev_supplier_status IS NULL
	)
  -- limit to requester messaging status update events
  AND ev.event_name = 'message-requester'
  -- limit to message status of 'Loaned' and 'CopyCompleted'
  AND (
  	evr.statusinfo__status = 'Loaned'
	OR evr.statusinfo__status = 'CopyCompleted'
	)
  -- removes partner messaging from overriding the status timestamp - MARKED FOR REVIEW/REMOVAL
  AND evr.messageinfo__reason_for_message != 'Notification'
  -- removes renewal messages from overriding the status timestamp - MARKED FOR REVIEW/REMOVAL
  AND ev.event_data::text NOT ILIKE '%RenewResponse%'
ORDER BY
-- ordering by the internal transaction ID and event timestamp (shipped) to ensure we get the first event for each transaction.
  itx.id, ev.timestamp ASC
-- END OF BASE QUERY  
) AS base
WHERE date_shipped BETWEEN date_trunc('month', CURRENT_DATE - INTERVAL '1 month')
                      AND date_trunc('month', CURRENT_DATE) - INTERVAL '1 second'
GROUP BY requester_org_id