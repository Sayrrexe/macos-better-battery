![Better Battery banner](Assets/Marketing/better-battery-banner.png)

# Better Battery

Better Battery is a lightweight macOS menu-bar app for watching battery charge, health, drain speed, screen-awake time, and low-battery alerts without opening System Settings.

It is built with SwiftUI and AppKit, ships as a small menu-bar utility, and keeps the interface compact enough for daily use.

## Features

- Menu-bar battery indicator with percentage and charging state.
- Popover dashboard with charge status, estimated time, current power, and recent drain.
- Battery health details: cycles, capacity, voltage, amperage, temperature, and health percentage where macOS exposes them.
- Low-battery notifications with configurable thresholds and sound.
- Minute-by-minute drain monitoring on battery, with adjustable power and duration thresholds.
- Top five CPU users, grouped by application, and a local history of the last five high-drain events.
- Russian and English UI language options.
- Custom color roles for healthy, balanced, low, critical, and charging states.
- Friendly mascot states for charge levels and charging.

## Battery drain

The app samples battery power once a minute while the Mac is awake and running on battery. Green means under 8 W, yellow means 8–12 W, and red means above 12 W by default. A single warning follows three full minutes above the threshold. Sleep, external power and missing samples break the interval. You can adjust the threshold and duration or turn off monitoring and alerts in Settings.

An exclamation mark appears beside the charge percentage when the app confirms high drain, even if Focus silences the banner. It clears when the next reading returns to the threshold or below, or when the monitoring interval ends.

The first CPU ranking appears after a minute. One fully occupied core counts as 100%. The ranking groups child processes with their apps and lists system services separately, showing a possible parent app when available. It can miss processes that exit between samples. A busy CPU suggests a possible cause of high drain. The watt reading covers the whole Mac.

The process list stays in memory. Each local event records the time, average power, duration and, when identified, the leading app or service at the time of the warning. Better Battery does not read command arguments, window titles, document names or tab titles, and never terminates other apps.

## Requirements

- macOS 13 Ventura or newer.
- Apple Silicon or Intel Mac supported by the SwiftPM build target.

## Install

1. Download the latest `Better-Battery-v0.1.N-macOS.dmg` from GitHub Releases.
2. Open the DMG.
3. Drag `Better Battery.app` to Applications.
4. Launch the app from Applications.

The v0.1 DMG is unsigned and not notarized. On first launch, macOS Gatekeeper may block it. Open System Settings, go to Privacy & Security, and allow Better Battery, or right-click the app and choose Open.

## Build Locally

```bash
swift build --disable-sandbox
export SDKROOT="$(xcrun --show-sdk-path)"
./script/test_average_drain.sh
./script/test_mascot_image_loading.sh
./script/test_segmented_contrast.sh
./script/test_drain_monitor.sh
./script/test_status_bar.sh
```

The regression scripts run directly with the Command Line Tools. The average drain and mascot scripts currently target Apple Silicon. The status bar test briefly displays a menu bar item with simulated readings and requires a macOS desktop session.

Create a release-style app bundle and DMG:

```bash
./script/build_app.sh 0.1.0 release
```

Run a local debug app bundle:

```bash
./script/build_and_run.sh
```

## Release Flow

Every push to `main` runs GitHub Actions, builds the app on macOS, calculates the next `v0.1.N` tag, creates an unsigned DMG, and publishes a GitHub Release with the DMG attached.

## License

Better Battery is released under the MIT License.
