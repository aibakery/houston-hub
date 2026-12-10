# Chronopost

Let your AI create shipments and returns, print labels, track parcels, compare your contract prices and manage collections.

Connect a **Chronopost contract** using its account number and associated web-service/Chronotrace password. Chronopost support can provide these credentials and confirm which products and collection services your contract enables. The separate Chronopost Pro online checkout account is not supported by this connector.

Shipment and collection permissions are independent and default to read. Creating shipments or collections can incur charges at your contract rates. Downloading an existing label does not buy postage again.

## What is included

- Single and multiple parcels, return shipments, PDF and ZPL labels, and label reprints.
- Shipment status and events, reference lookup, shipment search and PDF delivery proofs.
- Available products, contract price quotes and estimated delivery dates.
- Pickup-point search and details, including opening hours and closures.
- Collection constraints, national collection booking, tracking and cancellation.
- Shipment cancellation before the carrier takes charge.

Your AI learns the full arguments, examples and provider-specific fields through `help()`. Weights use kilograms and dimensions centimeters. Shipping timestamps use ISO 8601; search and rate dates use the carrier's `DD/MM/YYYY` format. Returns support PDF labels for contract-enabled products 4T, 5Y and 4U. Set the sender to the person returning goods and recipient to the merchant; the contract holder defaults to that recipient, with an explicit customer override for separate returns warehouses.

A successful shipment remains created even if its label cannot be saved: use its tracking number to retrieve the label again. After a timeout or partial result, check the shipment reference before trying to create it again.

## Limits

Calls handle at most 50 parcels, 100 repeated SOAP record values and 8 MiB of response data. Printable files must fit the 6 MiB decoded-file limit. Chronopost product eligibility, required contact/customs fields and cancellation rules still apply. Large searches have no pagination in the provider API; use short date ranges. Appointment fields are accepted on shipments, but appointment-slot search/reservation and international collection booking are outside this version.

Validation uses mocked provider responses and the live WSDL contract. No customer credentials or billable live shipments were used. Confirm enabled products, printing format and a representative shipment/return with your contract before operational use.

## Technical references

The wire records preserve the ordered input sequences and primitive types from these provider schemas:

- [Shipping and collection WSDL](https://ws.chronopost.fr/shipping-cxf/ShippingServiceWS?wsdl)
- [Tracking, delivery proof and cancellation WSDL](https://ws.chronopost.fr/tracking-cxf/TrackingServiceWS?wsdl)
- [Products, prices and delivery-time WSDL](https://ws.chronopost.fr/quickcost-cxf/QuickcostServiceWS?wsdl)
- [Pickup-point WSDL](https://ws.chronopost.fr/recherchebt-ws-cxf/PointRelaisServiceWS?wsdl)
- [Official e-commerce integrations](https://www.chronopost.fr/fr/plateformes-e-commerce), including the provider's WooCommerce module for response/cancellation and return-product behavior.

The Chronopost mark uses the original vector paths and colors from the [SVG reproduction on Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Logo_Chronopost.svg), attributed there to Chronopost's official catalogue and consistent with the current official integration guide. Embedded raster shading was removed to meet the hub's vector-only icon policy.
