# Security

## Reporting a problem

Please report security problems privately with
[Report a vulnerability](https://github.com/samircumsudzade/DellBar/security/advisories/new),
not as a public issue. Only the latest release gets fixes.

## What DellBar can access

| Access | Why | Limits |
|---|---|---|
| Accessibility | To catch the brightness, volume and mute keys | macOS lets an app with this permission see all key presses. DellBar checks for those keys, passes everything else on and stores none of it: [`MediaKeys.swift`](Sources/MediaKeys.swift) |
| System audio | To lower the sound when the monitor can't be reached | Sound is passed on in memory and never saved: [`OnMacAdjustment.swift`](Sources/OnMacAdjustment.swift) |
| Monitor control line | To change the monitor's settings | Undocumented Apple functions, as in every app of this kind: [`MonitorLink.swift`](Sources/MonitorLink.swift) |

Both permissions are optional; the sliders for brightness work without them. DellBar has no
networking code, no analytics, no updater and no third-party dependencies.

## Checking a download

Releases are built by [GitHub Actions](.github/workflows/release.yml) from the tagged source, not on
someone's computer. To confirm that a DMG came from there, with the [GitHub CLI](https://cli.github.com):

```bash
gh attestation verify ~/Downloads/DellBar-*.dmg --repo samircumsudzade/DellBar
```

Each release also has a `.sha256` file to compare with `shasum -a 256`.

The app is **not notarized by Apple**, which needs a paid developer account. That is why macOS asks
for confirmation at the first launch.
