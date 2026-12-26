# Contributing

Bug reports and pull requests are welcome. Reports of which monitors and converters work are
especially useful.

```bash
scripts/test.sh       # tests the monitor protocol against a simulated monitor
scripts/build.sh      # builds build/DellBar.app
scripts/install.sh    # builds, then installs to /Applications
scripts/make-dmg.sh   # builds the DMG
```

You need an Apple silicon Mac and the Command Line Tools (`xcode-select --install`). There are no
dependencies, and it should stay that way.

| File in `Sources/` | Job |
|---|---|
| `DDCProtocol.swift` | The monitor protocol (DDC/CI). No Apple frameworks, so it can be tested anywhere |
| `MonitorLink.swift` | The connection to the real monitor |
| `MonitorController.swift` | Current settings, sending changes, mute |
| `OnMacAdjustment.swift` | Brightness and volume on the Mac, when the monitor can't be reached |
| `MediaKeys.swift`, `AudioOutput.swift` | Keyboard keys, and when to take them |
| `AppDelegate.swift`, `PanelController.swift`, `LevelIndicator.swift`, `Logo.swift` | Menu bar, panel, on-screen bar |
| `CommandLineMode.swift` | `diagnose`, `get`, `set` |

`Icon/AppIcon.icon` opens in Apple's Icon Composer. `Icon/AppIcon.iconset` is the same logo as pictures.

## Releasing

Update `VERSION`, `CHANGELOG.md` and the two download links in `README.md` on `main`, then create a release on GitHub with a matching
new tag, such as `v1.4.0`, or push that tag. GitHub builds the DMG and adds it to the release.
