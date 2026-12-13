# Generic connector artwork

Email (IMAP/SMTP), Calendar (CalDAV) and Storage use matching Houston illustrations
instead of a provider logo. Branded connectors retain their provider marks.

## Drawing and review

Use Houston's [approved hero](https://github.com/aibakery/houston/blob/84f5149b/brand/agent-supercomputer/master.png)
and [original commissioned character sheet](https://github.com/aibakery/houston/blob/84f5149b/brand/agent-supercomputer/references/agent-characters.jpg)
as direct references for the drawing finish. These icons depict service objects;
the character sheet supplies the ink style, not characters to include.

Keep one crisp near-black contour per edge, with restrained natural pressure
changes at turns and overlaps. Outer contours establish the silhouette; finer
structural lines explain folds and paper layers. Use clean ivory and blue fills
and discreet overlap shading. Hatching should describe form only where needed.
Avoid inflated forms, large black wedges, broad shadow bands and decorative scratches.

Review beside details from the original hero at enlarged and actual 32, 40 and
48 pixel sizes, on light and dark backgrounds. Judge line hierarchy and contrast
together: a dark source line can still fade when reduced below one display pixel.
Preserve continuous main contours and clearly separated calendar date marks.
Do not globally thin the artwork based only on its enlarged appearance.

## Files and export

The shipping assets are `connectors/imap/icon.png`,
`connectors/caldav/icon.png` and `connectors/storage/icon.png`.
All were created and refined with built-in imagegen.
Crop to visible artwork bounds, ignoring near-transparent fringe pixels, then
resize to the connector contract's 1024×1024 PNG dimensions with alpha preserved.
Verify that visible artwork (at least 50% alpha) reaches every edge. Include no
empty border rows or columns; transparent silhouette corners are intentional.
Layout spacing belongs to the consuming UI, not the image file.

Houston generates 32, 64, 128 and 256-pixel PNG derivatives when publishing or
refreshing a connector, including an unchanged release missing derivatives.
The shared `assets.IconVariants` helper uses bounded area sampling with
premultiplied alpha. Derivatives are stored separately from the immutable source
bundle and each receives a SHA-256 hash of its encoded bytes. UI image sources
advertise these widths with the actual display size so browsers can account for
pixel density. SVGs remain vector images. Source previews retain the full PNG.

## Email prompts

Initial drawing inputs: original character sheet and approved hero.

> Use case: stylized-concept. Draw a single Houston Email connector illustration. STYLE REFERENCES: image 1 is the original commissioned artist character sheet; image 2 is the approved Houston hero. Study the disciplined crisp black ink of the ChatGPT ribbon folds and the hero's cream computer casings. No characters or computers in the result. Subject: a simple closed warm-ivory square paper envelope, slightly tilted, modest rounded paper corners, one triangular flap, two subordinate lower seams, one small plain rectangular pale-blue postage stamp. This is folded stationery, thin and flat. Use one decisive clean near-black contour with naturally restrained pressure variation, slightly heavier at overlaps and rounded turns, thinner along lit edges. Keep ink substantial enough to read clearly at 32 and 40 pixels; no disappearing hairline outer edges. Interior folds are finer than the outer contour. Every line has a hard crisp edge and solid opaque dark core. Clean almost-flat ivory fill, a clear pale blue stamp, at most one discreet flat warm shadow plane beneath flap. Just one tiny group of 3 purposeful fine dark hatch marks. The paper shape should be calm and precise, like an object drawn by the artist of the references. No inflated pillow shape, marker outline, big black wedges, airbrush, glossy gradients, glow, paper texture, grain, smudges, doubled contours or pale scratch marks. Compose as a tightly framed standalone near-square silhouette, complete visible outline touching image bounds, zero padding, no shadow outside silhouette. True transparent background, opaque cream interior; clean alpha edges without colored/white fringe. Square PNG. No words, letters, numbers, borders, surrounding scene or extra objects.

Cleanup inputs: initial Email drawing, approved hero and original character sheet.

> Use case: precise-object-edit. Image1 is the Email edit target. Images2 and3 are the approved Houston hero and original artist sheet, authoritative for clean ink finish. Make a bounded ink cleanup, preserving the envelope silhouette, composition, ivory paper, small blue stamp, and strong readability. Keep the current average OUTER contour weight: do NOT globally thin it. Introduce subtle natural pen-pressure changes along its long contours, gently slimmer lit top spans and slightly stronger corners/overlaps, roughly2:1 maximum variation, with a solid crisp black core throughout. Make the flap's main V slightly subordinate to the outer silhouette by reducing only its heaviest portions about15%, with neat restrained tapered joins. Keep the lower seams fine but distinct. Remove the broad tan shadow band underneath the flap entirely; retain only a very narrow localized warm overlap accent near the bottom tip. Remove the three decorative black slash marks at upper left entirely. No replacement hatch decoration. Keep the drawing disciplined and simple like the hero's hardware: clean near-black ink, almost-flat bright ivory and pale blue, no texture, fuzz, gradients, smudges, marker wedges or inflated geometry. Preserve a complete crisp alpha silhouette, true transparency, opaque interior. Tight artwork crop, zero internal padding. No added objects or text.

Optical-balance edit inputs: cleaned Email, cleaned Calendar, original character
sheet and approved hero. This adjusts Email's main contour for prominence beside
Calendar at actual UI sizes while keeping its folds subordinate.

> Use case: precise-object-edit. Image1 is the cleaned Email icon to edit. Image2 is the Calendar companion for optical balance; image3 is the original artist sheet and image4 the approved hero. Preserve the Email's exact shape, tilt, warm ivory fill, blue stamp, layout and restrained drawing. Make ONE small-size optical correction: the outer envelope silhouette currently disappears into gray at32–40px beside the calendar. Increase ONLY the dominant outer contour by about1.7x, in clean solid near-black ink. At1024px final image this contour should be about28–34px wide, with gently slimmer lit upper edges22–26px and modestly heavier lower corners34–38px. The contour must have a continuous opaque-looking dark core when reduced to32px. Preserve natural restrained pressure variation, without pooled black wedges or inflated corners. Keep the flap V subordinate at about55–65% of the outer weight, with a tiny gentle thickening at its central overlap only; the two lower seams stay fine. Keep stamp lines unchanged. Absolutely no thickening of all details, no uniform marker border, no new texture/hatching/shadow bands. Maintain clean near-flat cream and blue fills, precise single edges, true transparent background and opaque interior. Zero padding: entire visible silhouette touches all four image boundaries, do not clip the outline. Square PNG. No new elements.

## Calendar prompts

Initial drawing inputs: original character sheet and approved hero.

> Use case: stylized-concept. Create one compact Houston Calendar (CalDAV) illustration in the drawing style of the supplied sources. Reference1 is the original artist character sheet, reference2 is the approved hero; their precise editorial pen drawing is authoritative. Draw a small flat ivory paper calendar, slight natural tilt, a pale blue header, two small dark wire binding loops, six small dark ink date marks in two rows (one blue selected mark), and a subtle second sheet at the bottom. Clearly constructed paper object, modestly rounded corners, thin wire loops, no swollen shapes. Ink each edge with one confident clean black pen stroke, subtle organic pressure variation, slightly weighted joins and overlaps. Dominant contours should remain clear and dark at 32px, with slimmer structural interior lines and just two short delicate hatch strokes describing one paper overlap. Use a coherent contour hierarchy, not a uniform vector stroke and not large black taper wedges. Clean ivory and pale blue almost-flat fills; at most one tiny flat beige shadow where sheets overlap. No airbrushed shading, gloss, texture, grain, roughness, dry brush, glow, double edges or pale scratches. Six date marks should be small crisp solid ink rectangles or short dashes, not large outlined empty boxes. Keep the date sheet spacious. Compact near-square silhouette, tightly cropped to visible artwork without padding, full outline intact. True transparent background with opaque paper, clean alpha without colored or white fringe. Square PNG. No words, numbers, letters, characters, scenery, external cast shadow or decoration.

Cleanup inputs: initial Calendar drawing, cleaned Email companion, approved hero
and original character sheet.

> Use case: precise-object-edit. Image1 is the Calendar edit target. Image2 is the cleaned Email companion; images3 and4 are the approved hero and original artist sheet. Make a bounded cleanup only. Preserve the calendar's complete form, compact charcoal wire loops, ivory sheet, blue header, six small solid date marks including one blue, tilt and thin layered lower paper edge. Remove the three decorative diagonal slash marks at lower right, without adding other hatching. Match the Email's disciplined near-black pen line: keep the current average contour strength for 32px legibility, with modest organic pressure variation along long contours and gently weighted turns/overlaps, not a uniform vector outline and not oversized calligraphic wedges. Structural header separator is slightly finer than outer silhouette. Refine to one clean decisive crisp line per edge. The wire loops stay slender and well defined. Clean almost-flat ivory and pale-blue fills, only one discreet flat overlap accent between pages; no airbrush, gloss, texture, gradients, fuzz, double edges or colored fringe. Preserve solid date marks; do not change them to hollow boxes. No change of composition, no added objects, symbols, text or scene. Square PNG, opaque object on genuine transparent background, tightly cropped to visible artwork with zero padding and complete outline.

## Storage prompts

Initial drawing inputs: approved hero, original commissioned character sheet,
shipping Email and Calendar icons, all as style references. Generated with built-in
imagegen; the final export is `connectors/storage/icon.png`.

> Use case: stylized-concept. Create one new Houston Storage connector illustration. All four inputs are STYLE REFERENCES ONLY, not edit targets: image1 is the approved Houston hero, image2 the original commissioned artist character sheet, image3 Email and image4 Calendar are the shipping companion icons. Match their disciplined clean ink, ivory and pale-blue finish, especially the cream computer casings from the hero. Subject: one compact two-bay network storage enclosure, a near-square warm ivory casing with exactly TWO broad horizontal pale-blue drive fronts stacked vertically, each with one simple small dark slot/handle and one tiny blue status indicator. Slight restrained three-quarter perspective showing only a narrow right side and a little top, modest rounded manufactured corners, coherent precise construction. It must read as friendly storage hardware at32–48pixels, not a floppy disk, computer screen, safe, cupboard or database cylinder. No lettering, numbers, labels, logos, cables, characters or additional objects. Crisp single near-black contour per edge, restrained natural pen pressure changes with solid opaque core; main outer contour should remain as clear at32px as Email and Calendar, finer internal construction lines. At1024px, outer contour roughly24–32px with subtle local variation, subordinate inner lines roughly12–18px. No thick black wedges, doubled strokes or scratchy hatching. Clean nearly-flat warm ivory body and pale-blue drive fronts with at most a discreet flat warm overlap shadow on narrow side; no texture, grain, gloss, airbrush, gradients or external cast shadow. Compact balanced near-square silhouette filling the image. True transparent background, opaque object interior and clean alpha edges. Square1024x1024PNG. Full visible outline intact, tightly cropped to visible artwork with zero internal padding; silhouette reaches all four canvas edges without clipping.

Cleanup input: initial Storage drawing. This reduced details that became dark
flecks at 32 pixels and separated the bay outline from the chassis silhouette.

> Use case: precise-object-edit. Input image is the edit target: the Houston Storage connector illustration. Refine its small-size clarity only: remove the two decorative curved marks above the upper drive bay, make the two blue drive bay contours modestly thinner (about 60% of the outer chassis outline), and make drive-bay corners slightly less rounded. Keep the same compact two-bay storage enclosure, perspective, ivory body, pale blue panels, dark handles and blue indicator dots, silhouette and clean ink character. Solid opaque object interior, true transparent background, clean alpha edges. No new details, text, logos, texture or shadow. Square 1024px PNG, tight crop to intact outer outline with zero padding; object reaches all four edges without clipping.
