# Vélo

<img src="ios/App/Assets.xcassets/AppIcon.appiconset/icon.png" alt="Vélo icon" width="96" align="right">

Vélo records rides on an indoor exercise bike (vélo d'appartement). It connects to the bike and a heart rate strap over Bluetooth, shows your ride live in big numbers, and keeps every ride with charts, records and a weekly goal.

**Open the web app:** [awelusl20.github.io/velo](https://awelusl20.github.io/velo/)

## What it tracks

- **Live:** time, distance, calories, power, cadence, speed, resistance and heart rate with your training zone.
- **Hands-free:** the ride starts when you pedal, pauses when you stop and carries on when you pedal again.
- **Each ride:** charts, averages and maximums, time in heart rate zones, and a minute-by-minute table.
- **Over time:** minutes per week against your goal, and personal records such as longest ride and best 20-minute power.
- **Export:** TCX files for Strava, CSV, and a full backup you can restore on another device.
- **Apple Health (iPhone app):** each ride is saved as an indoor cycling workout with distance, calories, heart rate, power, cadence and speed.

There is a demo mode, so you can try everything without a bike.

## Which bikes work

Any bike or trainer that uses one of the standard Bluetooth fitness profiles:

| Profile | What it sends |
|---|---|
| Fitness Machine (FTMS) | Speed, cadence, power, resistance, calories, and sometimes heart rate |
| Cycling Power | Power, and often cadence and speed |
| Cycling Speed and Cadence | Wheel and crank turns, turned into speed and cadence |
| Heart Rate | Heart rate, from any Bluetooth chest strap or armband |

Some bikes only talk to their maker's own app in a private format. Vélo tells you when it finds one of these.

## Where it runs

| Device | How |
|---|---|
| Windows, Mac, Linux, ChromeOS | Open the web app in **Chrome** or **Edge**. Brave turns Bluetooth off by default. |
| Android | Open the web app in **Chrome**. |
| iPhone | The **App Store app** (coming), or the web app in the free [Bluefy](https://apps.apple.com/app/id1492822055) browser. Safari can't use Bluetooth. |

Firefox and Safari don't support Bluetooth on web pages.

## Privacy

No account, no ads, no analytics. Rides are stored only on your device, and Vélo never reads your Apple Health data. Read the full [privacy policy](https://awelusl20.github.io/velo/privacy.html).

## How it's built

The whole web app is one file, [`index.html`](index.html), with no libraries or build step. It decodes the standard Bluetooth packets itself and stores rides in the browser's IndexedDB.

The iPhone app in [`ios/`](ios) shows that same page inside a native shell:

| File | Role |
|---|---|
| [`App/Bluetooth.swift`](ios/App/Bluetooth.swift) | Finds devices with Core Bluetooth and passes raw packets to the page. Reconnects by itself, also with the phone locked. |
| [`App/Bridge.swift`](ios/App/Bridge.swift) | Messages between the page and Swift. Packets that arrive while the phone is locked are kept with their timestamps and replayed when it unlocks. |
| [`App/Health.swift`](ios/App/Health.swift) | Writes each ride to Apple Health with HealthKit. |
| [`project.yml`](ios/project.yml) | The Xcode project, generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| [`UITests/RideTests.swift`](ios/UITests/RideTests.swift) | Rides a simulated bike, saves to Apple Health and takes screenshots. |

Every push to `main` builds the app on a GitHub Mac and runs the ride test in the iPhone simulator ([workflow](.github/workflows/ios.yml)). Screenshots and any build errors are published to the [`ci-results`](https://github.com/Awelusl20/velo/tree/ci-results) branch.

To build on a Mac yourself:

```sh
brew install xcodegen
cd ios && xcodegen && open Velo.xcodeproj
```

## Problems or ideas

[Open an issue](https://github.com/Awelusl20/velo/issues). If your bike doesn't connect, include its brand and model, and the text under **Connection details** at the bottom of the Ride page.
