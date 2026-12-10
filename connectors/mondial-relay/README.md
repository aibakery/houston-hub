# Mondial Relay

Let your AI create shipments and customer returns, obtain printable labels, track parcels and find eligible Point Relais or lockers.

Read access includes tracking history, pickup-point search and opening hours, postal-code lookup, carrier status descriptions, and downloading existing label links. Create access additionally creates outbound shipments and returns using API2 Dual Carrier. Your carrier contract determines the available services, countries, insurance and returns.

PDF labels are available in 10×15 cm, A4 and A5. Thermal labels use the documented ZPL 200 dpi or IPL 204 dpi formats. All labels are saved as session files and return a signed download URL. Optional `path` selects the filename (or prefix for multiple parcels); the default is `mondial-relay/<trackingNumber>-<index>.<format>`. PDF results also retain `sourceUrl`, the provider download link for reprints. Download and keep labels promptly. The connector never re-creates a shipment to reprint a label.

## Coverage

| Workflow | Provider API |
| --- | --- |
| Create shipments and printed return labels | API2 `POST /api/shipment` |
| Download an existing PDF label | API2's signed Connect label link |
| Current status and tracking history | API1 `WSI2_TracingColisDetaille` |
| Search Point Relais/lockers or recheck one point | API1 `WSI4_PointRelais_Recherche` |
| Town and postal-code search | API1 `WSI2_RechercheCP` |
| Translate carrier status codes | API1 `WSI2_STAT_Label` |

Shipment inputs use kilograms and centimetres. Pickup search accepts kilograms and converts to API1 grams. Results preserve carrier status codes and tracking events; pickup points include addresses, opening hours, closure dates and distance in metres. Use the returned `locationId` when creating a pickup shipment. Return shipments use the customer as sender and the merchant as recipient.

One call creates one shipment, with up to ten parcels only when the contract supports the XL delivery service. A result can contain a confirmed shipment number and label errors; keep that number and retrieve the label in Connect instead of creating another shipment. A timeout or transport error can also occur after the carrier accepted a shipment. Check Connect before retrying.

Mondial Relay asks integrations to spread calls through the day as customers need them, rather than batch processing. Query tracking no more than 4–6 times per parcel per day and stop when complete. Pickup searches return at most 30 points; recheck a saved point before each order. Postal search returns at most 15 towns.

## Limits and sources

API1 shipment creation and label reprinting are no longer maintained for new integrations, so this connector uses API2. The documented APIs do not provide rate quotes, shipment cancellation, an account shipment listing or label retrieval by shipment number. Reprinting uses the label URL saved at creation or Connect. D+1 XOH requires a separate EDI dispatch process and is not exposed. Label-free QR returns require account-specific activation and are outside this first version. The APIs covered here exclude domestic Italy/Poland and UK flows described separately by the carrier.

- [Current API overview and usage rules, April 2025](https://storage.mondialrelay.fr/Presentation%20of%20WebServices.pdf)
- [API1 specification v5.14, January 2025](https://storage.mondialrelay.fr/solution-web-service-v514-FR.pdf)
- [API2 Dual Carrier v2.7.1, June 2024](https://storage.mondialrelay.fr/web-service-dual-carrier-v-271.pdf)
- [Live API1 WSDL](https://api.mondialrelay.com/WebService.asmx?WSDL)

Behavior fixtures validate request serialization, responses, access restrictions, proxy credentials, signature vectors and label files. Live account permissions and printed labels must still be validated with Mondial Relay before operational use.

The icon is the official mark from Mondial Relay's [communication kit](https://www.mondialrelay.fr/solutions-professionnels/nos-services-ecommercants/kit-de-communication). XML element and attribute names follow the official [request XSD](https://storage.mondialrelay.fr/Mondial-Relay-Shipment-API-.Request.1.0.xsd) and [response XSD](https://storage.mondialrelay.fr/Mondial-Relay-Shipment-API-.Response.1.0.xsd).
