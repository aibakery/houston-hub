# Colissimo

Let your AI prepare shipments and printable labels, track deliveries, find pickup points and handle customer returns.

Read access can validate shipment details, reprint labels, track parcels, find pickup points and their opening hours, check international delivery options, and find eligible mailbox collection dates. Shipping access additionally creates shipments, return labels, secured return codes, customs documents, handover manifests, and mailbox collections.

Labels and customs documents are saved as session files with download links. PDF is the default; supported Colissimo thermal-printer formats are also available. Preserve tracking numbers after creating shipments: a timeout can occur after Colissimo has accepted a shipment, so check or reprint before creating another.

Confirmed shipments keep their tracking number even if a label is missing or a file cannot be saved. The result then has `complete=false`, with `labelErrors` or `documentErrors` and any successfully saved files. Recover labels with `getLabel` or generate customs documents separately; do not recreate the shipment. Optional `outputFormat.returnType` explicitly emails return labels to the sender; internal output modes are unsupported.

## Coverage and limits

| Workflow | Colissimo API |
| --- | --- |
| Shipment validation and creation | SLS 3.1 `checkGenerateLabel`, `generateLabel` |
| Return labels and secured return codes | `generateLabel` with return products, `generateToken` |
| Label reprinting | `getLabel` (international non-GeoLabel exclusions apply; no CN23 reprint) |
| CN23 customs documents | Generated with shipment or separately through `generateCN23` |
| Handover manifests | `generateBordereauByParcelsNumbers`, up to 100 tracking numbers per connector call |
| Mailbox return collection | `getListMailBoxPickingDates`, `planPickup` |
| International undeliverable-return options | `getProductInter` (not prices) |
| Tracking and history | Tracking Timeline `timelineCompany` |
| Pickup points and lockers | Point Retrait V2 search by address/coordinates and lookup by ID |

All public weightKg inputs use kilograms; pickup-point calls convert them to carrier grams. Colissimo creates exactly one parcel per shipment. Files are bounded to an 8 MiB combined response and eight MIME parts per call. Provider events and business details remain available in results.

The current SLS 3.1 API does not expose shipment cancellation or rate quotes. Its introduction mentions manifest reprinting, but the live WADL and operation definitions omit that method; the connector therefore only creates manifests. Tracking, return products, international services and secured codes depend on your contract. This version does not cover the separate On Demand warehouse-collection service, document-upload API, or claims portal.

## Sources

- [SLS 3.1 documentation](https://www.applications.colissimo.entreprise.laposte.fr/doc-colissimo/redoc-sls/fr)
- [Current SLS REST operations](https://ws.colissimo.fr/sls-ws/SlsServiceWSRest/3.1?_wadl)
- [Point Retrait documentation](https://www.applications.colissimo.entreprise.laposte.fr/doc-colissimo/redoc-pdr/fr)
- [Tracking Timeline specification](https://www.colissimo.entreprise.laposte.fr/media/538/download)

The icon is the official mark from Colissimo's documentation. Mocked conformance checks cover requests, carrier responses, access restrictions and binary documents; live contract validation is still required before operational use.
