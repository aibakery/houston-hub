# Generic connector artwork

Email (IMAP/SMTP) and Calendar (CalDAV) use matching Houston illustrations instead of a
provider logo. Branded connectors retain their provider marks.

## Art direction and export

Use Houston's [approved hero](https://github.com/aibakery/houston/blob/84f5149b/brand/agent-supercomputer/master.png)
and [original commissioned character sheet](https://github.com/aibakery/houston/blob/84f5149b/brand/agent-supercomputer/references/agent-characters.jpg)
as direct references for the expressive ink line and restrained cream-and-blue palette.
The character sheet is a linework reference; these icons depict only their service objects.

Contours vary naturally from thin to thick, swelling at turns and overlaps and
tapering into finer paper folds. Keep selective delicate hatching, clean cream
fills and blue accents. Review at 32, 40 and 48 pixels as well as enlarged: main
contours must remain readable without becoming uniformly heavy marker outlines.

Both icons were refined with the built-in imagegen tool. Crop to the visible
artwork bounds, ignoring near-transparent fringe pixels, then resize to the
connector contract's 1024×1024 PNG dimensions with alpha preserved. Verify that
visible artwork (at least 50% alpha) reaches every edge. Include no empty border
rows or columns; transparent silhouette corners are intentional. Layout spacing
belongs to the consuming UI, not the image file.

The shipping assets live in `connectors/imap/icon.png` and
`connectors/caldav/icon.png`.

## Email prompts

Initial edit inputs: approved hero, original character sheet and previous Email icon.

> Use case: style-transfer. Redraw ONE small Houston connector illustration with the distinctive thin-to-thick pen line of the original Houston artwork. Reference 1: approved hero, authoritative finish and palette. Reference 2: original commissioned character sheet, authoritative expressive pressure-sensitive inking ONLY; do not depict characters. Reference 3: current connector icon, SUBJECT AND SILHOUETTE ONLY, discard its heavy uniform marker outlines. The essential correction is lively, beautifully controlled variable-width ink: fine hairline curves swelling into stronger dark strokes at turns and overlaps, elegant tapered stroke endings, weight changing continuously along each contour. Outer lines should vary visibly from fine to medium-weight, with selective stronger underside accents; interior construction lines should be substantially finer and taper away. Study the original sheet's Muse belly curves and ChatGPT ribbon overlaps for this ink rhythm. Clean and deliberate, not wobbly, fuzzy, distressed, sketchy or double-traced. Cream paper with warm ivory highlights, soft blue accent, a few delicate purposeful hatch strokes near folds. No thick uniform black border, no heavy glyph-like geometry, no bubbly app-icon or sticker style. Keep a clear compact silhouette legible at 32–48 px, but retain the crafted illustrative detail at larger sizes. True transparent background, opaque object, NO INTERNAL PADDING: artwork bounds touch all four edges without clipping any stroke. Square PNG, tightly framed near-square object. No text, numbers, characters, logo, cast shadow or scene. Subject: the same cream envelope with closed triangular flap and a small pale-blue postage stamp at upper right, slight jaunty tilt. Refine the corners to be gently folded paper rather than an inflated rounded square. Flap is a graceful slightly curved V, widest dark ink at the central overlap with fine tapered lower seam strokes. Tiny restrained paper hatching, subtle cream paper thickness along bottom. The stamp has a delicate scalloped ink edge and blue center; keep it subordinate to the envelope. Match the hero's delicate hand-drawn finish while preserving enough contour contrast for small UI sizes.

Optical-weight refinement inputs: the first edit, approved hero and original character sheet.

> Use case: precise-object-edit. Image 1 is the Email edit target; images 2 and 3 are the original Houston hero and artist character sheet for ink reference only. Preserve the envelope's exact drawing, paper shape, cream fill, stamp, pose and delicate hatching. Correct ONLY the structural ink's optical weight and color for a small 32–40 px icon: the current thin brown drawing disappears when reduced. Redraw the outer silhouette and flap folds in near-black ink, with distinctly pressure-sensitive thin-to-thick strokes. On a 1024px canvas the outer contour must vary continuously between approximately 14 and 42px, averaging 24px: slim along lit top edges, swelling at corners and lower edges. Main flap V should taper from 14px to a confident 38px central overlap, lower diagonal seams taper from 22px to 8px. This is around twice the optical weight of image 1, while retaining all of its expressive variation. Fine secondary hatch strokes stay delicate. Stamp outline thinner than silhouette. No uniform marker border and no round black tubular edges. Keep the elegant tapered pen line and all artwork identity. Strong visible near-black contour at 32px with fine-to-thick rhythm at 96px. No padding: artwork touches all four image bounds; opaque paper and genuine transparent background. No new objects, text, cast shadow, scene or characters.

## Calendar prompts

Initial edit inputs: approved hero, original character sheet, previous Calendar icon
and the first Email edit.

> Use case: style-transfer. Redraw ONE small Houston connector illustration with the distinctive thin-to-thick pen line of the original Houston artwork. Reference 1: approved hero, authoritative finish and palette. Reference 2: original commissioned character sheet, authoritative expressive pressure-sensitive inking ONLY; do not depict characters. Reference 3: current connector icon, SUBJECT AND SILHOUETTE ONLY, discard its heavy uniform marker outlines. The essential correction is lively, beautifully controlled variable-width ink: fine hairline curves swelling into stronger dark strokes at turns and overlaps, elegant tapered stroke endings, weight changing continuously along each contour. Outer lines should vary visibly from fine to medium-weight, with selective stronger underside accents; interior construction lines should be substantially finer and taper away. Study the original sheet's Muse belly curves and ChatGPT ribbon overlaps for this ink rhythm. Clean and deliberate, not wobbly, fuzzy, distressed, sketchy or double-traced. Cream paper with warm ivory highlights, soft blue accent, a few delicate purposeful hatch strokes near folds. No thick uniform black border, no heavy glyph-like geometry, no bubbly app-icon or sticker style. Keep a clear compact silhouette legible at 32–48 px, but retain the crafted illustrative detail at larger sizes. True transparent background, opaque object, NO INTERNAL PADDING: artwork bounds touch all four edges without clipping any stroke. Square PNG, tightly framed near-square object. No text, numbers, characters, logo, cast shadow or scene. Subject: the same warm ivory tear-off calendar, two binding rings, pale blue header, six small date squares arranged in two rows with one pale-blue selected square. Give paper a delicate curl and a thin layered bottom edge. Binding rings drawn with elegant fine-to-thick contours, no chunky black donut rings. Replace heavy solid-black date blocks with smaller, gracefully hand-drawn dark marks and a fine blue selected outline, keeping them clearly separate. Add just a few intentional fine tapered hatch strokes at the paper curl. Keep the date sheet spacious. The calendar must share the hero's expressive ink identity with visibly varied contour thickness and finely drawn inner paper lines. Reference 4 is the newly refined Email icon: match its finish and line-weight range as a companion.

Optical-weight refinement inputs: the first Calendar edit, refined Email icon,
approved hero and original character sheet.

> Use case: precise-object-edit. Image 1 is the Calendar edit target. Image 2 is the refined Email companion and the desired optical weight. Image 3 is the approved Houston hero and image 4 the original artist character sheet, for expressive inking only. Preserve the calendar's composition, cream paper, blue header, two loops, paper curl, six date positions and delicate hatching. Correct the structural ink's optical weight so the drawing stays clear at 32–40 px. Outer contour in near-black varying continuously from about 14px to 42px at 1024px resolution, average24px: fine on top lit edges and swelling at lower corners. Preserve the beautiful fine-to-thick tapered pen strokes; no uniform marker outline. Binding loops have thin lit edges, stronger underlapping contours, and crisp contrast. Header separator also varies thin-to-thick. Six date squares must remain clear at 32px: give the five dark date squares a strong variable-width near-black outline (about 12–24px), cream centers; selected square a clear medium blue variable-width outline. Retain delicate thin paper curl and selective fine hatch marks. Keep the hero's hand-inked character while matching the companion email's contrast. Do not add black donut shapes, heavy uniform geometry, fuzzy edges, characters, text, numbers, scenes or drop shadows. True transparent background, opaque paper, square PNG, tightly cropped with NO INTERNAL PADDING and visible silhouette reaching all four edges without clipping.
