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

Check each bundle's README and configured `help()` for exact fields, contract prerequisites and limitations. API credentials, product availability and billable live shipment/return validation remain customer-account checks; repository tests use synthetic credentials and deterministic provider fixtures.
