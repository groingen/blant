# Emblem assets

Reference: `Emblem-reference.jpg` (user-provided).
App icon source: `AppIcon-source.png`; packaged by `Icon.swift` and `make-icon.sh`.
Sidebar asset: `../Resources/Emblem-lines.png`; rendered as a gold alpha template by SwiftUI.
Both bitmap variants were prepared with the built-in imagegen tool.

## Icon prompt
Use case: precise-object-edit. Asset type: macOS app icon source, square image. Adapt the attached image to a square canvas ONLY by extending the dark stone texture above and below it. Preserve the entire original image in the center without cropping, distortion or changing its emblem. Keep the exact golden geometric snakes and triangles, the gold lighting and the original dark stone background. The full composition including both snakes and bottom triangle tip must fit in the square; minimal margin, no text, no additional shapes, no rounded corners or external frame (packaging applies the macOS shape). Preserve reference emblem as faithfully as possible. Output square.

## Sidebar prompt
Create a precise FLAT LINE ART tracing of the attached emblem. Output a TRANSPARENT background PNG. Only solid, opaque single-color gold (#D9BA78) strokes on transparent pixels. NO GLOW, NO BLOOM, NO SHADOW, NO TEXTURE, NO REFLECTION, NO BEVELS. Do not extract photographic light or yellow halo. Redraw as clean vector-style lines: large central inverted triangle, smaller upright triangle above, two polygonal snakes along left and right and the inner snake triangulation. Exact original silhouette and arrangement, full uncropped emblem. Hollow interiors completely transparent. All strokes crisp, uniform gold lines, 6px wide at 1024px scale. This is a small UI logo: clean mathematical strokes, not a glowing photographic cutout. No text.
