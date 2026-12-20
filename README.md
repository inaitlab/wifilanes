# WiFi Lanes

A macOS app that watches your Wi-Fi, shows who is crowding your channel, and recommends the
channel and width to set on your router.

- **Main window** (opens at launch, Dock icon), with two pages switched from the toolbar:
  - **Monitor:** connection details (SSID, BSSID, PHY mode, band, channel/width, Tx rate, signal,
    noise, SNR), an interference summary, the recommendation, and the top channel options.
  - **Channels:** a spectrum chart of every network in 2.4/5/6 GHz, each drawn at its full width,
    plus ranked options with scores and an explanation.
- **Menu bar (optional):** a Wi-Fi icon with the current channel, tinted orange (fair) or red (poor).
  Click it for a compact popover. You can turn it off in Settings › Show in menu bar.
- **Notifications:** a strong new neighbor on your channel, or SNR below your threshold for 3 scans in a row.

macOS 14+, Swift 6, SwiftUI + Swift Charts + CoreWLAN. No third-party dependencies.

## Install

Download **WiFiLanes-<version>.dmg** from the [latest release](https://github.com/inaitlab/wifilanes/releases/latest),
open it and drag **WiFi Lanes** to Applications. Or with Homebrew:

```bash
brew tap inaitlab/tap
brew trust inaitlab/tap        # newer Homebrew asks you to trust third-party taps once
brew install --cask wifi-lanes
```

A clean install doesn't need your password. If Homebrew asks for it:

- **WiFi Lanes is already in Applications.** macOS stops your terminal from changing an installed app, so
  Homebrew retries as root. Allow your terminal in System Settings › Privacy & Security › App Management,
  or quit the app, move it to the Trash and install again. Your settings are kept.
- **Your account can't write to `/Applications`** (not an admin). Use your own Applications folder:

```bash
brew install --cask --appdir=~/Applications wifi-lanes
```

From version 1.1, Homebrew also installs a `wifi-lanes` command: on its own it opens the app, and `wifi-lanes scan`
prints one scan and the channel scores. Network names may be missing there, because macOS only shows
them to programs with Location access.

On first launch, allow Location access: macOS only shows Wi-Fi network names to apps that have it.
Your location is never stored or sent anywhere. Signed with Developer ID and notarized by Apple.

## Build

```sh
open WiFiLanes.xcodeproj          # then Run (⌘R)
# or
xcodebuild -project WiFiLanes.xcodeproj -scheme WiFiLanes -destination 'platform=macOS' build
xcodebuild -project WiFiLanes.xcodeproj -scheme WiFiLanes -destination 'platform=macOS' test
```

The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen).
The generated `.xcodeproj` is checked in, so you only need XcodeGen if you edit `project.yml`
(`xcodegen generate`).

Useful launch arguments (Scheme › Run › Arguments):

| Argument | Effect |
|---|---|
| `--mock` | Use the built-in sample environment instead of the real radio |
| `--scan-once` | Print one real scan plus the scoring to stdout, then quit |
| `--mock-dense=100` | Use a generated crowded environment (100 networks, or any count) for stress and UX checks |

Logs go to the unified log under subsystem `io.github.inaitlab.wifilanes`:
`log stream --predicate 'subsystem == "io.github.inaitlab.wifilanes"' --level debug`. Network names and BSSIDs show as `<private>`;
use `--scan-once` to see them.

## Signing

Identity settings live at the top of `project.yml`:

```yaml
APP_BUNDLE_ID: io.github.inaitlab.wifilanes   # change to your own reverse-DNS ID
DEVELOPMENT_TEAM: 3GYFC32TY6              # your team ID
CODE_SIGN_STYLE: Automatic
```

Edit them and run `xcodegen generate`, or change *Signing & Capabilities* in Xcode.

- **Apple Development** (default): automatic signing, fine for running on your own Mac.
- **Developer ID** (to share outside the App Store): Product › Archive › Distribute App ›
  Developer ID, then let Xcode notarize. Hardened Runtime is already on and the app is not sandboxed.

Entitlements (`WiFiLanes/App/WiFiLanes.entitlements`):
`com.apple.security.personal-information.location`. That is the Hardened Runtime entitlement that
lets the app use Location Services.

## Location permission

macOS hides Wi-Fi names (SSID) and hardware addresses (BSSID) from apps without Location permission.
WiFi Lanes asks once at first launch. It never reads your location.

- **Allowed:** names and BSSIDs appear everywhere.
- **Denied:** channels, widths, signal and noise still work, and so do the scoring and recommendations.
  Networks show as "Unnamed network", and the popover shows a banner with a button to the right page in
  System Settings. To turn it on later: **System Settings › Privacy & Security › Location Services ›
  WiFi Lanes**. Names appear after an automatic rescan a few seconds later.

If the prompt never appears, click **Allow Location Access** in the app; after 2 seconds it offers to
open Location Settings instead. This can happen when a copy with a different signature already has a
decision on file. (`tccutil reset Location` doesn't help: it fails on recent macOS.) Debug builds use
their own ID, `io.github.inaitlab.wifilanes.dev`, so they keep separate settings and permissions.

## How scoring works

All of this is in `Analysis/ChannelMath.swift` and `Analysis/ChannelScorer.swift`. Both are pure and
unit-tested.

### 1. Frequency spans

Each network becomes a frequency span in MHz from its primary channel and width:

- **5 and 6 GHz:** wide channels are fixed blocks, so the primary channel plus width identifies the block
  (ch 40 @ 80 MHz → channels 36–48 → 5170–5250 MHz). 160 MHz covers 36–64 or 100–128 on 5 GHz, and
  1–29, 33–61, … on 6 GHz.
- **2.4 GHz:** 20 MHz centered on the channel. For 40 MHz, CoreWLAN doesn't say which side the second
  half is on, so WiFi Lanes assumes above for ch 1–7 and below for ch 8–13.
- **Unknown width** counts as 20 MHz.

### 2. Averaging

WiFi Lanes keeps the last 5 scans. For each network, it averages the power in milliwatts across those
5 scans, counting 0 mW for any scan where the network was missing:

`P̄ = (1/N) Σ 10^(RSSI/10)`

A network seen once at −88 dBm therefore averages to −95 dBm, so one passing hotspot can't flip the
recommendation.

### 3. Interference on a candidate channel

Your own network doesn't count. Neither do other networks from the same radio, such as a guest SSID
(same channel, and a BSSID that differs only in the first or last octet). Neighbors get the same
treatment: a router's guest/IoT SSIDs share its radio and airtime, so each neighboring radio counts
once, at its strongest SSID. When BSSIDs are hidden, your network is matched by exact
channel and closest RSSI.

```
o  = overlapMHz(network, candidate) / networkWidth       # share of its energy that lands on you
k  = 2 if the overlap is partial, else 1                 # misaligned overlap (2.4 GHz) can't share
                                                         # airtime politely, so it counts +3 dB
I  = Σ k · o · P̄   (mW)
I_dBm = 10·log10(I + 10^(−95/10))                         # −95 dBm noise floor
```

### 4. Score from 0 to 100

```
interference penalty = 70 × clamp((I_dBm + 95) / 50, 0, 1)    # −95 dBm → 0, −45 dBm or worse → 70
width penalty        = 0 / 4 / 10 / 18 for 0 / 1 / 2 / 3 halvings below the widest width considered
                       (80 MHz, or 160 if you already use 160; always 0 on 2.4 GHz)
DFS penalty          = 8 if the channel touches 52–144 (5 GHz)
weather-radar        = 4 more if it touches 120–128 in a region with a 10-minute radar check
score                = 100 − all penalties
```

**Candidates:**
- 2.4 GHz: 20 MHz only, on 1, 6 and 11. Where channel 13 is legal (Europe, Japan, UK, China, Australia,
  India) 5, 9 and 13 are candidates too, so the 1/5/9/13 plan can win when it's clearer.
- 5 and 6 GHz: every complete 20/40/80 (and 160) MHz block. 5 GHz includes U-NII-4 (169–177), so
  165/40, 165/80 and 149/160 appear where the region allows them.

**Region (Settings › Router › Region):**
- **Automatic** (default): the channels your Mac reports as legal where it is
  (`CWInterface.supportedWLANChannels()`), named after the Mac's country code
  (`CWInterface.countryCode()`). If the Mac gives no list, the built-in table for that country is used.
  If nothing is known, WiFi Lanes sticks to the widely supported set (2.4 GHz 1–11, 5 GHz 36–165,
  6 GHz 1–233) and never suggests 12–13 or 169–177.
- **A fixed region**, to plan for a router in another country, whatever the Mac says:

| Region | 2.4 GHz | 5 GHz | 6 GHz | Weather radar (10-min check) |
|---|---|---|---|---|
| United States / Canada | 1–11 | 36–64, 100–144, 149–165 | 1–233 | – |
| Europe (EU / EEA / CH) | 1–13 | 36–64, 100–140 | 1–93 | 120–128 |
| United Kingdom | 1–13 | 36–64, 100–140, 149–165 | 1–93 | 120–128 |
| Japan | 1–13 | 36–64, 100–144 | 1–93 | – |
| China | 1–13 | 36–64, 149–165 | – | – |
| Australia / New Zealand | 1–13 | 36–64, 100–116, 132–144, 149–165 | 1–93 | (120–128 not allowed) |
| India | 1–13 | 36–64, 100–140, 149–165 | – | – |
| All channels | 1–13 | 36–177 | 1–233 | – |

  These are the usual indoor rules, simplified. Power limits and per-country exceptions aren't
  modeled. The tables are in `Analysis/Regions.swift`.

Blocked ranges are shaded on the chart as "Not allowed in <region>", and the Channels page shows the
region in use. In regions with a weather-radar rule, options touching 120–128 lose 4 more points
(`weatherRadarPenalty`) and are labelled "10-min radar check", because the router must listen for
10 minutes before using them.

**Your router (Settings › Your router):** untick any 20 MHz channels your router's channel menu
doesn't offer, and optionally set its widest width (5 and 6 GHz). That's enough to describe any router: wider
options are only suggested when every 20 MHz channel in the block is available, which is how router
menus are built. Example: an NTT XG-100NE lists 36–64 and 100–140 at 20 MHz (no 144), so its 40 MHz
menu ends at 136 and its 80 MHz menu ends at 128. Unticking 144 reproduces both.

Ties go to non-DFS, then wider, then the lower channel. A switch is only recommended if it beats your
current channel by **10 or more points**.

Narrower widths come with a speed trade-off. When the pick is narrower than the next width up on the
same block, and that wider block would pick up at least 3 dB more interference, the explanation says
so and names what the wider block would hit.

All explanation text is built from these numbers: overlap counts, the strongest interferer compared with
your own signal, how many recent scans were clean, and DFS status.

### Worked example (the sample environment, `MockScanner`)

You: HomeNet-5G, ch 36 @ 80 MHz, −58 dBm. Neighbors: Aterm-8F21 40/80 at −52, 44/40 at −63, 36/20 at −70,
52/80 at −75, 100/80 at −82, 157/20 at −84 and 165/20 at −80.

| Option | Interference | Penalties | Score |
|---|---|---|---|
| **149 / 40** | none → −95 dBm | width 4 | **96** ← recommended |
| 116 / 80 | none | DFS 8 | 92 |
| 149 / 80 | 157/20 at −84 → −83.7 dBm | interference 16 | 84 |
| 36 / 80 (current) | −52, −63, −70 → −51.6 dBm | interference 61 | 39 |

### Health (menu-bar tint and status pill)

Health is the worse of these two grades:
- Current-channel score: 70 or more is good, 35–69 is fair, under 35 is poor.
- SNR: 25 dB or more is good, 15–24 is fair, under 15 is poor. If the driver doesn't report noise,
  SNR is shown as "–" and only the channel score counts (no low-SNR alerts).

## Monitoring and notifications

- History resets when you move to another channel, access point or network, after a gap of more than
  15 minutes (sleep), and when Wi-Fi is turned off. A scan while disconnected doesn't count as a move,
  so a brief drop keeps the 5-scan average.
- On launch, WiFi Lanes shows the results macOS already has while it runs its first scan.
- Scans run on a background queue at 30 s, 1 min (default) or 5 min intervals, and the Rescan button
  waits at least 30 s too. Two cases are quicker, 8 s after the previous scan: when Wi-Fi changes
  state, and the first 3 scans after launch or a move, because a single scan often misses networks.
- **New interference:** a network stronger than −70 dBm that overlaps your channel and wasn't there
  in any of the recent scans. Nothing is sent during the first 3 scans, including right after you change channel or
  network, or when Location access changes.
- **Low SNR:** SNR below your threshold (default 20 dB) for 3 scans in a row.
- At most one notification of each kind every 30 minutes.

## Project layout

```
WiFiLanes/
  App/         WiFiLanesApp (main Window, MenuBarExtra, Settings), AppNavigation, Info.plist, entitlements
  Model/       ScanModels (Sendable value types)
  Scanning/    WiFiScanner (CoreWLAN), MockScanner, LocationAuthorizer
  Analysis/    ChannelMath, ChannelScorer, Regions   ← pure, unit-tested
  Monitoring/  Monitor (state + scan loop), Notifier + AlertRules, AppSettings
  Views/       MainWindow (+ MonitorView), MenuBarPopover, MenuBarLabel, MetricTile, InterferenceCard,
               RecommendationCard, AdvisorWindow (Channels page), ChannelChart, OptionCard,
               SegmentedControl, SettingsView, Styles
  Assets.xcassets/  App icon (regenerate with `swift tools/make-icon.swift`)
WiFiLanesTests/  ChannelMath, ChannelScorer, AlertRules, MultiRegion and Stress tests + fixtures
```

## Crowded environments

`StressTests` runs the analysis on 100, 300 and 1,000 generated networks (`DenseMockScanner`) and
checks it scales linearly. On an M4 Max: 100 networks ≈ 11 ms for all three bands, 1,000 ≈ 100 ms;
a chart with ~500 networks renders in ≈ 50 ms. Set `QA_OUT` (as `TEST_RUNNER_QA_OUT` with
xcodebuild) to a folder to get PNG renders of the chart, Channels page, Monitor cards and popover.

The chart stays readable when crowded: fills thin out as the count grows, neighbors weaker than
−80 dBm are drawn faint, and networks overlapping your channel are outlined orange.

## Limitations

- Scans run on demand, and macOS may return cached results for networks it saw recently.
- 6 GHz networks only appear if your Mac supports 6 GHz.
- 320 MHz (Wi-Fi 7) is not reported by CoreWLAN, so it isn't modeled.
- DFS availability depends on your router. WiFi Lanes limits itself to channels legal in your
  region and flags DFS channels, but it can't see your router's own channel list.
- If Location is granted while the app is running, scans from before and after are not averaged
  together (they identify networks differently), so the average restarts.

## License

MIT. See [LICENSE](LICENSE).
