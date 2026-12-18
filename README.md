# Ship Hunter for iPad (native, v0.1)

A fully native SwiftUI app for iPad mini. The web prototype (heysamadams.github.io/ship-hunter) is the spec.
It uses MapLibre for the chart, connects over TCP to the Ship Hunter receiver (192.168.4.1:10110), polls Open Waters for Cellular AIS,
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
- Chart: Esri Ocean base and reference, plus OpenSeaMap seamarks and lanes (switch in Settings). Day and Night.
  Tiles are cached while you use the app. A full offline download for the BC coast is next.
- Helicopter: your blue AS365 icon, track vector, distance rings (automatic or fixed sets) with tags at about 2 o'clock and green arrows, and a magenta course line to the selected ship.
- Locate button in the top bar: follow the helicopter in Track Up (Forward or Centred). Panning stops following.
  The compass button switches between Track Up and North Up.
- Top bar: clock (tap to save a time, hold to see saved times), T HDG, M HDG, GS and the locate button.
- Ships: our receiver (AIS, blue chip) has priority over Cellular AIS (CELL, green chip) for 3 minutes.
  Signal age turns amber at 1 minute, and the ship fades with a dashed ring at 3 minutes.
  Anchored and moored ships, and ship names, are hidden below zoom 13. The selected ship always shows.
- Ship panel (style B): name, status and destination, source and age, Follow, T and M lines (HDG and COG),
  and the 4 boxes Ship Speed, Distance, Intercept Heading (°M) and Time to Target.
- Ship list: search, sort by Distance, Alphabetical or Recent, and a vessel type filter.
- Settings: same groups and defaults as the prototype (your own settings), plus the receiver connection page, Cellular AIS Source and Messages Received (decoded or raw).
- Keep Screen On.

## Not in v0.1 yet (from the prototype)
Offline chart download for the BC coast, depth contours, pilot stations, north-coast routes, control zones,
the two-finger measure tool, Export and Import Settings, and the World Magnetic Model
(magnetic variation uses the same simple BC fit as the prototype for now).

## Project layout
- `ShipHunter/App`: app entry
- `ShipHunter/Model`: settings, ships, navigation maths (distance, bearing, intercept), app state
- `ShipHunter/Services`: receiver (TCP/UDP), AIS NMEA decoder, Cellular AIS feed, GPS and Demo Flight
- `ShipHunter/Map`: MapLibre chart, ship and helicopter layers, chart style
- `ShipHunter/Views`: map screen, top bar, ship panel, ship list, settings

Files dropped into the `ShipHunter` folder are added to the app automatically (Xcode synchronized folder).
