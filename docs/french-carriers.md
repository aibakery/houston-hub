# French parcel carriers

Colissimo, Mondial Relay and Chronopost expose the same common operations where their provider APIs support them. Credentials are configured once per connection; callers never provide passwords or signing keys in operation arguments.

## Common interface

`createShipment(options)` and `createReturn(options)` use `sender`, `recipient`, `parcels`, `productCode`, `format`, `path`, `senderReference` and `recipientReference` where the provider accepts them. Parcel weights use `weightKg` and dimensions use `lengthCm`, `widthCm` and `heightCm` where supported. Addresses use `address`, `address2`, `postalCode`, `city`, `countryCode`, `email`, `phone` and `mobilePhone`; providers differ in their name/company requirements.

All three provide `trackShipment(trackingNumber)` and `findPickupPoints(options)`. Creation returns a `trackingNumber` and `labels` containing session file paths and signed download URLs with format/content-type metadata. A confirmed shipment retains its number if saving a label fails; `complete=false` identifies an incomplete result to recover without recreating the shipment. Provider details remain available under `raw` where useful. Status descriptions and event codes retain carrier semantics rather than pretending their lifecycles are identical.

| Capability | Colissimo | Mondial Relay | Chronopost |
| --- | --- | --- | --- |
| Shipment creation and printable labels | SLS REST | API2 XML | Shipping SOAP |
| Returns | Return product, optional return code | Return collection mode | Contract return product |
| Label reprint | `getLabel` by tracking number | `downloadLabel` with the label URL returned at creation; no supported API1 ID reprint | `getLabel` by tracking/reservation number |
| Tracking | Timeline | API1 status and events | Tracking and reference search |
| Pickup points | Address, coordinates, detail | Point Relais/lockers, hours and closures | Address search and detail |
| Rates | Not exposed by the supported API | Not exposed by the supported API | Contract quotes and eligible products |
| Cancellation | No documented operation in supported APIs | No documented operation in supported APIs | Shipment and collection cancellation |
| Customs | Labels and customs documents | Provider-specific international flows | Customs records on shipments |
| Dispatch manifests | Create manifest | Not exposed | Not exposed by supported APIs |
| Collection | Return-mailbox dates and booking | Collection mode selected at shipment creation | National collection booking, constraints and tracking |
| Additional lookup | International delivery options | Postal codes and status descriptions | Delivery estimate and delivery proof |

## Real differences

- Colissimo creates one parcel per request. Its SLS interface uses `nonMachinable` instead of dimensions. Shipping dates are `YYYY-MM-DD`; label formats include explicit page size and printer resolution.
- Mondial Relay's API2 creates labels while API1 supplies tracking and point searches. Only supported delivery modes allow multiple parcels. Scheduling a shipping date is not exposed. Existing label links expire, so save the file returned during creation. Tracking must not exceed the provider's 4–6 calls per parcel per day and should stop after a terminal status.
- Chronopost accepts up to 50 parcels in this connector, uses an ISO timestamp for shipping and `DD/MM/YYYY` for rate/search dates. Collection permission is separate; shipment creation does not implicitly book a collection. Its SOAP input records preserve documented provider-specific fields for customs and collections.

Use configured `help()` for exact fields and the references below for provider contracts and limits. API credentials, product availability and billable live shipment/return validation remain customer-account checks; repository tests use synthetic credentials and deterministic provider fixtures.

## Colissimo implementation notes

Labels and customs documents are saved as session files with download links. PDF is the default; supported Colissimo thermal-printer formats are also available. Preserve tracking numbers after creating shipments: a timeout can occur after Colissimo has accepted a shipment, so check or reprint before creating another.

Confirmed shipments keep their tracking number even if a label is missing or a file cannot be saved. The result then has `complete=false`, with `labelErrors` or `documentErrors` and any successfully saved files. Recover labels with `getLabel` or generate customs documents separately; do not recreate the shipment. Optional `outputFormat.returnType` explicitly emails return labels to the sender; internal output modes are unsupported.

### Coverage and limits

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

### Sources

- [SLS 3.1 documentation](https://www.applications.colissimo.entreprise.laposte.fr/doc-colissimo/redoc-sls/fr)
- [Current SLS REST operations](https://ws.colissimo.fr/sls-ws/SlsServiceWSRest/3.1?_wadl)
- [Point Retrait documentation](https://www.applications.colissimo.entreprise.laposte.fr/doc-colissimo/redoc-pdr/fr)
- [Tracking Timeline specification](https://www.colissimo.entreprise.laposte.fr/media/538/download)

The icon retains the parcel symbol and gradient from [Colissimo's official SVG](https://www.applications.colissimo.entreprise.laposte.fr/doc-colissimo/images/Colissimo.svg), without its wordmark. Mocked conformance checks cover requests, carrier responses, access restrictions and binary documents; live contract validation is still required before operational use.

## Chronopost implementation notes

Your AI learns the full arguments, examples and provider-specific fields through `help()`. Weights use kilograms and dimensions centimeters. Shipping timestamps use ISO 8601; search and rate dates use the carrier's `DD/MM/YYYY` format. Returns support PDF labels for contract-enabled products 4T, 5Y and 4U. Set the sender to the person returning goods and recipient to the merchant; the contract holder defaults to that recipient, with an explicit customer override for separate returns warehouses.

A successful shipment remains created even if its label cannot be saved: use its tracking number to retrieve the label again. After a timeout or partial result, check the shipment reference before trying to create it again.

### Limits

Calls handle at most 50 parcels, 100 repeated SOAP record values and 8 MiB of response data. Printable files must fit the 6 MiB decoded-file limit. Chronopost product eligibility, required contact/customs fields and cancellation rules still apply. Large searches have no pagination in the provider API; use short date ranges. Appointment fields are accepted on shipments, but appointment-slot search/reservation and international collection booking are outside this version.

Validation uses mocked provider responses and the live WSDL contract. No customer credentials or billable live shipments were used. Confirm enabled products, printing format and a representative shipment/return with your contract before operational use.

### Technical references

The wire records preserve the ordered input sequences and primitive types from these provider schemas:

- [Shipping and collection WSDL](https://ws.chronopost.fr/shipping-cxf/ShippingServiceWS?wsdl)
- [Tracking, delivery proof and cancellation WSDL](https://ws.chronopost.fr/tracking-cxf/TrackingServiceWS?wsdl)
- [Products, prices and delivery-time WSDL](https://ws.chronopost.fr/quickcost-cxf/QuickcostServiceWS?wsdl)
- [Pickup-point WSDL](https://ws.chronopost.fr/recherchebt-ws-cxf/PointRelaisServiceWS?wsdl)
- [Official e-commerce integrations](https://www.chronopost.fr/fr/plateformes-e-commerce), including the provider's WooCommerce module for response/cancellation and return-product behavior.

The Chronopost icon retains only the cyan parcel symbol, using the original vector path and color from the [SVG reproduction on Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Logo_Chronopost.svg), attributed there to Chronopost's official catalogue and consistent with the current official integration guide. The wordmark and embedded raster shading are omitted.

## Mondial Relay implementation notes

PDF labels are available in 10×15 cm, A4 and A5. Thermal labels use the documented ZPL 200 dpi or IPL 204 dpi formats. All labels are saved as session files and return a signed download URL. Optional `path` selects the filename (or prefix for multiple parcels); the default is `mondial-relay/<trackingNumber>-<index>.<format>`. PDF results also retain `sourceUrl`, the provider download link for reprints. Download and keep labels promptly. The connector never re-creates a shipment to reprint a label.

### Coverage

| Workflow | Provider API |
| --- | --- |
| Create shipments and printed return labels | API2 `POST /api/shipment` |
| Download an existing PDF label | API2's signed Connect label link |
| Current status and tracking history | API1 `WSI2_TracingColisDetaille` |
| Search Point Relais/lockers or recheck one point | API1 `WSI4_PointRelais_Recherche` |
| Town and postal-code search | API1 `WSI2_RechercheCP` |
| Translate carrier status codes | API1 `WSI2_STAT_Label` |

Setup independently offers **Track parcels** (API1 tracking and pickup-point
searches) and **Create shipments** (API2 creation and label downloads). Each
choice enables only its own inputs, exports and proxy routes. Creation alone
needs only API2 credentials; callers supply an already-known pickup-point ID
when the delivery mode requires one.

Shipment inputs use kilograms and centimetres. Pickup search accepts kilograms and converts to API1 grams. Results preserve carrier status codes and tracking events; pickup points include addresses, opening hours, closure dates and distance in metres. Use the returned `locationId` when creating a pickup shipment. Return shipments use the customer as sender and the merchant as recipient.

One call creates one shipment, with up to ten parcels only when the contract supports the XL delivery service. A result can contain a confirmed shipment number and label errors; keep that number and retrieve the label in Connect instead of creating another shipment. A timeout or transport error can also occur after the carrier accepted a shipment. Check Connect before retrying.

Mondial Relay asks integrations to spread calls through the day as customers need them, rather than batch processing. Query tracking no more than 4–6 times per parcel per day and stop when complete. Pickup searches return at most 30 points; recheck a saved point before each order. Postal search returns at most 15 towns.

### Limits and sources

API1 shipment creation and label reprinting are no longer maintained for new integrations, so this connector uses API2. The documented APIs do not provide rate quotes, shipment cancellation, an account shipment listing or label retrieval by shipment number. Reprinting uses the label URL saved at creation or Connect. D+1 XOH requires a separate EDI dispatch process and is not exposed. Label-free QR returns require account-specific activation and are outside this first version. The APIs covered here exclude domestic Italy/Poland and UK flows described separately by the carrier.

- [Current API overview and usage rules, April 2025](https://storage.mondialrelay.fr/Presentation%20of%20WebServices.pdf)
- [API1 specification v5.14, January 2025](https://storage.mondialrelay.fr/solution-web-service-v514-FR.pdf)
- [API2 Dual Carrier v2.7.1, June 2024](https://storage.mondialrelay.fr/web-service-dual-carrier-v-271.pdf)
- [Live API1 WSDL](https://api.mondialrelay.com/WebService.asmx?WSDL)

Behavior fixtures validate request serialization, responses, access restrictions, proxy credentials, signature vectors and label files. Live account permissions and printed labels must still be validated with Mondial Relay before operational use.

The icon is the official mark from Mondial Relay's [communication kit](https://www.mondialrelay.fr/solutions-professionnels/nos-services-ecommercants/kit-de-communication). XML element and attribute names follow the official [request XSD](https://storage.mondialrelay.fr/Mondial-Relay-Shipment-API-.Request.1.0.xsd) and [response XSD](https://storage.mondialrelay.fr/Mondial-Relay-Shipment-API-.Response.1.0.xsd).
