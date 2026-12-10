# Generic connector artwork

Email (IMAP/SMTP) and Calendar (CalDAV) use matching Houston illustrations instead of a
provider logo. Branded connectors retain their provider marks.

The style reference is Houston's landing-page
[connector-libraries illustration](https://github.com/aibakery/houston/blob/84f5149b/app/internal/web/static/illustrations/connector-libraries.webp).
Both icons were refined with the built-in imagegen tool, tightly cropped to their
nontransparent artwork bounds, then resized to the connector contract's 1024×1024
PNG dimensions with alpha preserved. The shipping assets live in
`connectors/imap/icon.png` and `connectors/caldav/icon.png`.

These are small UI icons: review them at 32, 40 and 48 pixels, not just enlarged.
Use strong continuous ink contours and simple cream-and-blue shapes. Avoid fine
hatching that disappears when scaled down. Include no empty border rows or columns
inside the files; transparency around the silhouette's corners is intentional.
Layout spacing belongs to the consuming UI, not the artwork.

## Email refinement prompt

Inputs: the original Email icon (edit target) and the landing-page illustration
above (style reference).

> Use case: style-transfer. Asset: production Houston Email (IMAP/SMTP) connector icon displayed at 32–40 pixels. Image 1 is the existing envelope EDIT TARGET. Image 2 is the landing-page STYLE REFERENCE. Redraw the envelope with much stronger optical weight: crisp near-black continuous outer contour roughly 45 pixels thick on a 1024 pixel canvas, interior flap lines roughly 30 pixels thick. Preserve the cream envelope, slightly tilted pose and pale blue postage stamp, but simplify stamp to a chunky readable blue square with a plain dark border. Remove tiny scratchy hatching and thin fold lines. Flat warm cream paper, a restrained blue accent with sufficient saturation, only one simple lower paper-shadow shape. Clean confident hand-inked silhouette, subtle human irregularity without rough fuzzy edges. This must look like a carefully drawn Houston illustration, remain recognizable at 32 px and have strong contrast. Compose a taller, compact near-square envelope so the silhouette fills both canvas dimensions. NO PADDING: tight artwork bounds against all four image edges, no surrounding blank margin, do not cut off any of the outer outline. True transparent background with opaque paper. Square PNG. No words, letters, numbers, backdrop, cast shadow, scene or extra objects.

## Calendar refinement prompt

Inputs: the original Calendar icon (edit target) and the refined Email icon
(style and line-weight reference).

> Use case: style-transfer. Asset: production Houston Calendar (CalDAV) connector icon displayed at 32–40 pixels. Image 1 is the existing calendar EDIT TARGET; image 2 is the refined email STYLE AND LINE-WEIGHT REFERENCE. Redraw calendar to match email's strong crisp near-black contours, warm cream paper, restrained bright pale-blue accent and gently human ink shapes. Outer contour roughly 45 pixels thick on a 1024 pixel canvas, essential interior lines roughly 30 pixels. Preserve a compact slightly tilted tear-off calendar with two binding loops, blue header, six generous date squares in two rows, one selected blue square. Make date squares smaller than in original, separated by ample cream space so they remain distinct at 32px. Remove all thin hatching and fuzzy texture. Keep just one clear lower paper layer, no cast shadow. Simplified, polished and crisp like Houston landing-page illustration, not dimensional plastic or glossy emoji. NO PADDING: tightly frame entire artwork with its silhouette touching all four canvas edges; do not cut off contour. True transparent background and opaque cream paper. Square PNG, compact near-square silhouette. No numbers, words, letters, extra objects, surrounding scene, background or border.
