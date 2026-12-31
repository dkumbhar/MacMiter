# MacMiter application and feature artwork

![Split Pane, the shipped app icon](app-icon.png)

![Three MacMiter icon concepts](icon-options.png)

| Concept | Direction |
|---|---|
| **Split Pane** (bundled) | A clear window divided into two zones. Its outer silhouette and straight division read well at small Finder sizes. |
| Window Stack | Overlapping windows and a forward arrow highlight fast window switching. |
| Focus Grid | Four framing corners emphasize layout control without visually resembling the system Dock. |

All artwork was created for MacMiter with rectangle, stroke, and gradient drawing in [`scripts/generate_app_icons.swift`](../../scripts/generate_app_icons.swift). It uses no copied Apple or third-party images, icon fonts, or exported SF Symbols. The menu bar continues to use a single system-symbol template rather than the full-color application icon.

## Feature set

![MacMiter’s fifteen feature icons](feature-icons.png)

The set covers all nine roadmap tools, plus previews, menu-bar declutter, Finder enhancements, the Dock Lock experiment, Launch at Login, and Window Snapping. Feature artwork is displayed at tool entry points and in module settings; MacMiter keeps the monochrome system menu bar status item. Next to text, icon images are decorative for VoiceOver. This artwork is dedicated under [CC0 1.0 Universal](../../Resources/ARTWORK-LICENSE.md). The app and generator code retain their existing license.

`Resources/MacMiter.icns` and the feature PNGs are checked in so normal packaging needs no art-generation dependencies. To regenerate using the local Apple SDK, run from the repository root:

```sh
art="$(mktemp -d /tmp/macmiter-icon.XXXXXX)"
swift scripts/generate_app_icons.swift "$art" 0
iconutil -c icns "$art/MacMiter.iconset" -o Resources/MacMiter.icns
cp "$art"/FeatureIcons/*.png Sources/MacMiterApp/Resources/FeatureIcons/
cp "$art"/{app-icon,icon-options,feature-icons}.png docs/design/
```

The optional last argument is `0` for Split Pane, `1` for Window Stack, or `2` for Focus Grid. The generator also renders the complete review sheets and feature assets. Finder, App Switcher and small-size rendering are still covered by on-device checks.
