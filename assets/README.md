# Brand sources

Not compiled into the app. The asset catalog under `Overture/Resources/Assets.xcassets`
is generated from these, so regenerate it after changing one.

| File | Feeds | Notes |
|---|---|---|
| `overture-icon.png` | `AppIcon.appiconset` (10 renditions, 16 to 1024) | The Dock, Finder, Spotlight and the About panel. Wants a background plate so it reads against any backdrop. |
| `menubar-glyph.png` | `MenuBarIcon.imageset` (18/36/54pt) | Must stay a bare shape on transparency: it is rendered as a template, so macOS throws the colours away and keeps the silhouette. A plated icon would show up as a filled block in the menu bar. |
| `favicon.ico`, `favicon.png` | nothing yet | Web artifacts, kept for when the project gets a page. |
