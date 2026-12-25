# Ship Hunter for iPad (native, v0.1)

A fully native SwiftUI app for iPad mini. The web prototype (heysamadams.github.io/ship-hunter) is the spec.
It uses MapLibre for the chart, connects over UDP to the Ship Hunter receiver (192.168.4.1:10110, TCP as a backup), streams Cellular AIS live from Open Waters,
and takes the helicopter position from the iPad's own GPS.

## What you need
- A Mac with Xcode 26 (or newer)
- Your Apple Developer account signed in to Xcode (Settings › Accounts)
- An App Store Connect app record with the bundle ID `com.heysamadams.shiphunter`

## First build (about 10 minutes)
1. Double-click `ShipHunter.xcodeproj`. Xcode downloads MapLibre 7.1 by itself; the first time takes a minute or two.
2. Click the **ShipHunter** target, open **Signing & Capabilities**, and pick your **Team**.
   Leave "Automatically manage signing" on.
3. Plug in the iPad mini (or choose it over Wi‑Fi), select it at the top of Xcode, and press **Run** (⌘R).
   On the iPad, allow **Local Network** and **Location** when asked.
   To test on the ground, turn on Settings › Testing › **Demo Flight**.

## Upload to TestFlight
1. At the top of Xcode, choose **Any iOS Device (arm64)** as the destination.
2. **Product › Archive**. When the Organizer opens, click **Distribute App › App Store Connect › Upload**.
3. After about 5 to 15 minutes the build appears in App Store Connect › TestFlight. Add it to your internal testing group.
   Internal testers don't need Apple's review.
4. On each iPad, install **TestFlight** from the App Store, sign in with your Apple ID, and install Ship Hunter.
5. For every new upload, raise **Build** (CURRENT_PROJECT_VERSION) by 1 in the target's General tab.

The app says it uses no non-exempt encryption (`ITSAppUsesNonExemptEncryption = NO`), so App Store Connect won't ask about export compliance.

## What's in v0.1
- Chart: our own map of the BC coast, all of it inside the app (about 120 MB), so it needs no internet. Day and Night. Zooms in to 18.
  Depth lines at 5, 10, 20, 30, 50 and 100 m and deeper, from the 10 m seabed grid of Natural Resources Canada (NOAA's in U.S. waters); more of them show as you zoom in.
  Shipping lanes, buoys, lights, marinas and anchorages come from OpenStreetMap. Shipping Lanes and Depth Lines have switches in Settings.
  The north helicopter boarding station (54°19.0'N 131°02.5'W) is a dashed circle of 1 nm radius in the colour of the shipping lanes, and always shows.
  Full detail covers 46.5–57°N, 136–122°W; beyond that there is only a simple overview. How the files are made and their licences: `MapData/README.md`.
- Helicopter: your blue AS365 icon, track vector, distance rings (automatic or fixed sets) with tags at about 2 o'clock and green arrows, and a magenta course line to the selected ship.
- Locate button in the top bar: follow the helicopter in Track Up (Forward or Centred). Panning stops following.
  The compass button switches between Track Up and North Up.
- Everything that floats over the map is Apple's Liquid Glass (iPadOS 26; a drawn look before that): the bars, pills, buttons, pop-ups and gPad.
- Top bar (always there): tail number, COG (°M, then °T), GS and the locate button. Settings › Helicopter › Tail Number picks C-GTVV or C-GTVD by hand.
  Tap the tail number to save a time, hold it to see saved times. Settings › Display › Clock shows the clock there instead.
- Pull-down row (glass, only with a ship selected): ship's name, DCT (straight bearing to the ship, °M), DST and ETE (60 minutes at most, then 60+). The pills line up with the row above: COG over DCT, true COG over DST, GS over ETE.
  Swipe it up to tuck it away, tap or swipe down to bring it back.
  Settings › Display › Matt's Magenta (off by default) shows DCT in the colour of the course line.
- Ships: our receiver (AIS, blue chip) has priority over Cellular AIS (CELL, green chip) for 3 minutes.
  A ship not heard for 10 minutes is marked as old: it fades with a red dashed ring, on the map, in the list and in the ship panel
  (3, 5 or 10 minutes in Settings › Map › Mark Ships as Old After).
  Anchored and moored ships, and ship names, are hidden below zoom 13. The selected ship always shows.
- Ship panel: icon, name and an X to close it, then four evenly spaced pills: the age with its source (AIS or CELL), and the ship's HDG and COG (°M) and SOG. Swipe up on it to add true HDG and COG under the magnetic ones;
  swipe down to put them away, and again to hide the panel. Tap an open spot on the map to deselect the ship.
- Ship list: search, sort by Distance, Alphabetical or Recent, and a vessel type filter.
- Receiver connection: the app says hello to the hunter every 2 seconds (`SHIPHUNTER HELLO` to UDP port 10110), and the hunter answers `SHIPHUNTER OK` and sends
  every sentence to that iPad alone. This needs the Local Network permission but not Apple's multicast entitlement, which is only for broadcasts (Apple TN3179).
  7 seconds without anything from the hunter counts as lost. `SHIPHUNTER BYE` signs out. A receiver that doesn't answer (an older hunter program, or the
  Raspberry Pi) is used over TCP after 3 seconds, and the app keeps saying hello, so it moves to UDP by itself.
- Settings: same groups and defaults as the prototype (your own settings), plus the receiver connection page, Cellular AIS Connection and Messages Received (decoded or raw).
  Restore Default Settings (near the bottom, two taps) puts every setting back except the tail number and API token; saved times stay too.
- gPad (the scratchpad): pencil button at the bottom right opens a general pad over the lower half of the map (finger or Apple Pencil, swipe down to close).
  Undo takes back the last stroke, erase or clear, Erase shows a circle and removes only what is inside it, Clear takes two taps, and + adds a page (up to 10; arrows turn them, and a page left blank goes away).
  The writing stays until cleared. Off by default: Settings › Display › gPad turns the button on.
- Keep Screen On.
- Breadcrumbs (Settings › Breadcrumbs, both off by default), only drawn while a ship is selected:
  - Helicopter (green): starts 30 ft above where it was standing, also in a hover at 0 kn, and stops after 5 minutes standing still. Each breadcrumb
    clears after 1, 2, 4 or 6 hours (4 to start with). The iPad's pressure sensor measures the climb (iOS asks for Motion & Fitness once; without it, GPS altitude is used),
    and 40 kn always counts as flying. Stored only on the iPad; switching them off erases them.
  - Selected ship (light blue): 3, 6, 12, 18 or 24 hours (12 to start with). They start with one Open Waters request per tap
    (a few KB, about 10 for 24 hours), then grow from what the app hears.
    Without internet they only go back to when the app first heard the ship. Kept in memory, not saved.
- Run in Background (Settings › Receiver, off by default): the helicopter's breadcrumbs keep recording and ships from the receiver keep coming in
  while another app is open or the screen is locked. It uses iOS's background location mode with "While Using" permission, so iOS shows its location indicator.
  Cellular AIS always pauses off screen, so it uses no cellular data there. It uses more battery. Swiping the app away stops it.
  When it's off, the app hangs up from the receiver as it leaves the screen, so it doesn't hold one of the 4 connections.

## Not in v0.1 yet (from the prototype)
The other pilot stations, north-coast routes, control zones,
the two-finger measure tool, Export and Import Settings, and the World Magnetic Model
(magnetic variation uses the same simple BC fit as the prototype for now).

## Before inviting outside testers or releasing publicly
Not needed for internal TestFlight testers (people on the developer team). Apple reviews the app for anyone else.
- **Why it uses background location.** Apple rejects the location background mode in apps without a feature that needs live location in the
  background (guideline 2.5.4). In the review notes, name the helicopter breadcrumbs: they record the path flown while a pilot is in another app.
  Both Helicopter Breadcrumbs and Run in Background are off by default, so tell the reviewer to turn them on.
- **Privacy policy**, linked in App Store Connect and inside the app (5.1.1). Cover that the helicopter's breadcrumbs stay on the iPad, and that Open Waters is asked
  for the area on screen (the map itself is in the app). Fill in App Privacy in App Store Connect to match.
- **Review notes:** the receiver is separate hardware, so point the reviewer to Settings › Testing › Demo Flight and attach a video of it connected.

## Project layout
- `ShipHunter/App`: app entry
- `ShipHunter/Model`: settings, ships, navigation maths (distance, bearing, intercept), app state
- `ShipHunter/Services`: receiver (UDP sign-in, TCP), AIS NMEA decoder, Cellular AIS feed, GPS and Demo Flight
- `ShipHunter/Map`: MapLibre chart, ship and helicopter layers, chart style; `Files` holds the map itself
- `ShipHunter/Views`: map screen, top bar, ship panel, ship list, settings
- `MapData`: the scripts that make the map files (not part of the app)

Files dropped into the `ShipHunter` folder are added to the app automatically (Xcode synchronized folder).


## Data licences (Open Waters CELL ships)

CELL ships come from Open Waters on Sam's paid Region plan: the raw AIS feed (`wss://ais.openwaters.io/v1/nmea?bbox=...`,
about 120 bytes a report, decoded by `AISDecoder`), plus `/v1/vessels` snapshots. The stream is compressed (permessage-deflate). There is no JSON fallback. Plan:
Region plan (commercial use, 2,500 square degrees, 10 streams). The app follows https://openwaters.io/ais/faq/license/:

| Rule | How the app meets it |
|---|---|
| Credit each source used in the view, with its licence link | Each Open Waters answer names its sources and credit lines; each raw sentence names its station in its TAG block (`s:`). The app keeps the `source` with every ship (`Ship.cellSource`) and credits only the sources of CELL ships being shown: a line beside the map (bottom right) and under the ship list. Tapping it opens **Data Sources**, one row per source with its licence link. |
| Screenshots keep the credit | The credit is drawn on the map itself whenever CELL ships are shown. |
| BarentsWatch (NLOD 2.0) must credit both BarentsWatch and the Norwegian Coastal Administration | `CellLicence.complete` adds the Norwegian Coastal Administration if a BarentsWatch credit lacks it. |
| Digitraffic (CC BY 4.0), volunteer receivers (ODbL 1.0) | Credited as above. The app builds no public derivative database, so ODbL share-alike doesn't apply. |
| AISHub: display with credit only, no passing on of messages, positions or tracks | The app only displays ships. It has no export, share, feed or API for ship data (Export Settings holds settings only). |
| aisstream.io: no published terms, shuts down 31 Dec 2026 | Records whose source is `aisstream` are dropped and never shown (`CellLicence.allowed`). |
| No redistribution (feed, API response or download) | None in the app. The token stays on the iPad (Keychain) or in a git-ignored `Secrets.xcconfig`. |
| Indicate changes (e.g. smoothing or interpolating positions) | The app draws each ship where it last reported. It doesn't smooth, interpolate or predict positions. A late AISHub report is ignored rather than moving a ship backwards; nothing is altered. If prediction is ever added, label it on screen. |
| Commercial use needs a paid plan | Sam has the Region plan. |
