<div align="center">

<img src="Icon/preview.png" width="160" alt="DellBar logo: a half-filled glass level">

# DellBar

**Control your Dell monitor's brightness and volume from the Mac menu bar and keyboard.**

Built by **samjum**

[![CI](https://github.com/samircumsudzade/DellBar/actions/workflows/ci.yml/badge.svg)](https://github.com/samircumsudzade/DellBar/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/samircumsudzade/DellBar)](https://github.com/samircumsudzade/DellBar/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<a href="https://github.com/samircumsudzade/DellBar/releases/download/v1.4.0/DellBar-1.4.0.dmg"><img src="https://img.shields.io/badge/Download_for_Mac-0a84ff?style=for-the-badge&logo=apple&logoColor=white" height="44" alt="Download for Mac"></a>

Free · Apple silicon · macOS 14.4 or later

<a href="https://buymeacoffee.com/samjum"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" height="48" alt="Buy me a coffee"></a>

</div>

Can't change the brightness or volume of an external Dell monitor from your Mac? Plug a monitor such as the
Dell S2725HSM into a MacBook, and the brightness and volume keys do nothing for it. You are left with the
buttons on the monitor. DellBar is a free menu bar app that makes the keys work and adds sliders.

- **Made for Dell monitors.** Tested on the Dell S2725HSM. It should work with other Dell monitors, and probably
  with other brands too. [More about monitors](#which-monitors)
- **Your keyboard keys work.** Volume and mute control the monitor while sound plays through it. Brightness
  controls the screen your pointer is on.
- **Works with converters that block commands.** Many USB-C to HDMI converters do. DellBar then adjusts the
  picture and sound on the Mac instead.
- **More settings where possible:** contrast, sharpness, color mode, RGB and input.
- **Private.** No networking code, no analytics, no third-party dependencies.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14.4 or later.

### 1. Download

**[Download DellBar](https://github.com/samircumsudzade/DellBar/releases/download/v1.4.0/DellBar-1.4.0.dmg)**. If your browser asks whether to allow the download, click **Allow**.
Open the DMG and drag **DellBar** onto **Applications**.

### 2. Allow

The first time you open DellBar, macOS shows this warning. That's expected: it appears for every downloaded app
that Apple hasn't checked.

<img src="docs/first-launch.png" width="257" alt="macOS warning: DellBar Not Opened, with the buttons Move to Trash and Done">

> [!IMPORTANT]
> Click **Done**. Don't click the blue **Move to Trash** button, which deletes the app.

1. Open DellBar from Applications and click **Done** on the warning.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Next to the message about DellBar, click **Open Anyway** and confirm with your password or Touch ID.
   If another warning appears, click **Open Anyway** again.
4. macOS then asks for two permissions, also found under **Privacy & Security**. Allow both:

| Permission | What it's for |
|---|---|
| **Accessibility** | Using the keyboard's brightness, volume and mute keys |
| **Screen & System Audio Recording** | Lowering the volume when the monitor can't be reached. DellBar records nothing, though macOS may show its recording indicator |

You do this once per version. DellBar isn't notarized by Apple because that takes a paid
developer account. If you'd rather not trust a download, [check where it was built](SECURITY.md#checking-a-download)
or [build it yourself](#build-it-yourself).

### 3. Use

Click the half-filled capsule in the menu bar, or press your brightness and volume keys.

### Set up the monitor

1. In the monitor's menu, turn on **Others → DDC/CI**.
2. Click **ⓘ** in DellBar. If it says the monitor isn't answering, set the monitor's own brightness and volume
   to 100 once with its buttons. After that the sliders do the rest.

## Tips

- Click the menu bar icon for the sliders. **⋯** has *Open at Login* and *Quit*.
- Hold **Shift-Option** with a brightness or volume key for small steps.

## If something doesn't work

| Problem | Try |
|---|---|
| There is no **Open Anyway** button | Open DellBar again, click **Done**, and go straight back to **Privacy & Security**. The button disappears after about an hour |
| You clicked **Move to Trash** | Drag DellBar from the DMG onto Applications again |
| No sound through the monitor | Allow **Screen & System Audio Recording**, or switch off *Control Volume on the Mac* in the **⋯** menu |
| Keyboard keys do nothing | Allow **Accessibility**. After an update, remove DellBar from that list and add it again |
| Only brightness and volume appear | Your converter probably blocks commands. One whose maker states DDC/CI support gives you the rest |

To see what your connection can do, run this in Terminal:

```bash
/Applications/DellBar.app/Contents/MacOS/DellBar diagnose
```

Still stuck? [Open an issue](https://github.com/samircumsudzade/DellBar/issues/new/choose) and include that output.

### Which monitors?

| Monitor | What to expect |
|---|---|
| **Dell S2725HSM** | Tested, through a USB-C to HDMI converter that blocks commands |
| **Other Dell monitors** | Should work. DellBar is tuned to how Dell monitors respond |
| **Other brands** | Probably work if they support DDC/CI, the standard for controlling monitors. Some color mode or input names may be wrong |
| **Any monitor or converter that blocks commands** | Brightness and volume should still work, adjusted on the Mac |

DellBar controls one monitor at a time and picks a Dell first. Does it work with yours?
[Tell us which monitor you have](https://github.com/samircumsudzade/DellBar/issues/new), so others know.

When DellBar adjusts things on the Mac, it darkens the picture rather than the backlight, so it can't go
brighter than the monitor's own setting.

## Build it yourself

```bash
xcode-select --install
```

```bash
git clone https://github.com/samircumsudzade/DellBar.git
```

```bash
cd DellBar && scripts/install.sh
```

`scripts/make-dmg.sh` makes the DMG. [CONTRIBUTING.md](CONTRIBUTING.md) explains the code.

## Uninstall

Switch off *Open at Login* in the **⋯** menu, quit DellBar, and move it to the Trash.

## Support

DellBar is free. If it saves you from reaching behind your monitor, you can
[buy me a coffee](https://buymeacoffee.com/samjum). ☕

## Credits and license

Built by samjum. [MIT License](LICENSE).

The protocol details were learned from [m1ddc](https://github.com/waydabber/m1ddc),
[MonitorControl](https://github.com/MonitorControl/MonitorControl),
[Dell-Control](https://github.com/Sankew/Dell-Control) and [delldisplay](https://github.com/tatimblin/delldisplay),
and the audio setup from [AudioCap](https://github.com/insidegui/AudioCap).

DellBar is an independent project. It is not made, endorsed or supported by Dell. Dell is a trademark of Dell Inc.
