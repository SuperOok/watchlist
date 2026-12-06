# App-Icon neu erzeugen

Das Icon ist das Endbild der Match-Animation (`Watchlist/Views/PopcornMatchIcon.swift`).

```bash
sed '/#Preview/,$d' Watchlist/Views/PopcornMatchIcon.swift > /tmp/Popcorn.swift
xcrun swiftc -parse-as-library -o /tmp/render-icon /tmp/Popcorn.swift tools/RenderAppIcon.swift
/tmp/render-icon Watchlist/Assets.xcassets/AppIcon.appiconset/AppIcon.png
```
