# Ship Hunter for iPad (native, v0.1)

A fully native SwiftUI app for iPad mini. The web prototype (heysamadams.github.io/ship-hunter) is the spec.
It uses MapLibre for the chart, connects over TCP to the Ship Hunter receiver (192.168.4.1:10110), streams Cellular AIS live from Open Waters,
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
  Lights and lit buoys, with the buoys' names, come from the Canadian Coast Guard's List of Lights (2026 Edition). Shipping lanes, unlit
  buoys, marinas and small boats' anchorages, and the U.S. side, come from OpenStreetMap, which has few of them north of Vancouver Island. Shipping Lanes, Buoys and Lights
  (with marinas, anchorages, rocks and wrecks), Pilot Stations and Depth Lines have switches in Settings, all on by default.
  Zooming in: at 9 the major lights and all but the small buoys show, without names; at 10 come all the other marks and names: the small buoys,
  the smaller lights, beacons, marinas and anchorages, and the names of buoys and lighthouses. The yellow buoys, which are drawn bigger, also show their
  place; at 13 the other buoys' places follow, and rocks and wrecks.
  The 80 lighthouses of coastal B.C., Washington, and Alaska within 100 nm of Prince Rupert show their name from zoom 10.
  The 115 official ship anchorages of the Port of Vancouver, Nanaimo, the Southern Gulf Islands, Constance Bank, Royal Roads, Kitimat and Prince Rupert show the
  pilots' full code (E04, VHA, NA1, CPA, RRA, KAN, P08) from zoom 10 where there is room, and all of them a little further in.
  Around Prince Rupert, out to 50 nm and into Alaska, all islands on the official Canadian and U.S. lists have their name from zoom 10; where there's no room for all, the better known ones win.
  The north helicopter boarding station (NTS, 54°19.0'N 131°02.5'W) is a dashed circle of 1 nm radius in the colour of the shipping lanes, and always shows; its code and name come on at zoom 10.
  The five stations where a pilot boat meets the ships (Brotchie Ledge BRO, Sand Heads SHD, Cape Beale CBL, Pine Island PIN, Triple Island TPL) are the same with a radius of 0.5 nm,
  from zoom 8. The pilots' code comes on at 10, "Pilot Boarding" at 11, and Pine Island's season (May 1 to October 1) at 12.
  Race Rocks South (RSZ) and East (REZ), Tango Alpha (TAZ) and Patos Island (PTS), where helicopters take the pilots off outbound tankers, have no published position. They have 1 nm circles in the middle of the outbound lane.
  TAZ is Sam's own waypoint. The other three sit where the tankers were in 2026. At PTS the marked lane has a gap; it is in the middle of the lane drawn on across it.
  Settings › Map › Pilot Stations hides all of these; NTS stays.
  Prince Rupert has no charted shipping lanes. A purple line there shows the way the ships really go, from NTS past Triple Island to the container terminal,
  averaged from their tracks in 2026. It has a gap at each station's circle.
  Two shorter lines, not connected to it, show the other ways ships take: north of buoy D75 and north of the Kinahan Islands. Settings › Map › Prince Rupert Common Ship Routes hides them all, on by default.
  From NTS down Hecate Strait and through Principe Channel to Kitimat, the way the gas carriers go, a dashed outline shows the mid-channel corridor of the North Coast Waterway Management Guidelines (November 2024, voluntary), and the five stretches for one gas carrier at a time are shaded like the zone between the lanes down south.
  Same purple, with no line down the middle (Sam). Settings › Map › Mid-Channel Corridor hides it, on by default. It is open in Wright Sound, where the guidelines have none, stops 0.25 nm before the NTS circle and ends off Emsley Cove, where their last picture does.
  Airspace: control zones with their layers, restricted and advisory areas, with names and heights, from Transport Canada's Designated Airspace
  Handbook and the FAA. Settings › Map › Airspace, off by default. It is for reference only (Sam), so the app doesn't
  say when a newer handbook is out. Putting one in is step 11 of [MapData/README.md](MapData/README.md).
  Aviation waypoints: small teal dashed circles from zoom 9, like the buoys, with names from 10 in the buoys' text size, picked from Sam's list of VFR checkpoints. 80 are over water, islands or the shore;
  the 52 inland ones are left out. Settings › Map › Aviation Waypoints is Off to start with, Shipping Lanes (the 25 within 1.5 nm of the edge of a lane, and Terra-Nova and Garry Point) or All.
  Step 12 of [MapData/README.md](MapData/README.md) says how they are picked.
  Full detail covers 46.5–57°N, 136–122°W; beyond that there is only a simple overview. How the files are made and their licences: `MapData/README.md`.
- Weather: wind at Environment Canada's lighthouses, buoys and stations on land in B.C., as a small arrow with the speed in knots beside the station, so the buoy or light stays in view (Sam).
  The arrow points where the wind blows to, in true, and turns with the map. From zoom 8, under the ships. A tap opens the readings: wind from in magnetic with true in brackets under it, speed, gust, waves, when it was measured and published,
  and at staffed lighthouses the keeper's visibility and sea state with their own time. Straight from api.weather.gc.ca and dd.weather.gc.ca about once a minute while the app is on screen (`Services/WindWatch.swift`). No wind shows as a dot and a 0.
  When one of these services moves to another address, change it in `weather.json` in the ship-hunter repository (heysamadams.github.io/ship-hunter/weather.json): the app looks there when it opens and every 6 hours, keeps the last good
  addresses, and has today's built in (`Model/WeatherAddresses.swift`). Only addresses of the Canadian and U.S. governments' weather services are accepted.
  After 90 minutes a reading fades, after 3 hours it is off the map (a keeper's report after 4). Stations above 300 m are left out.
  Airports have the same arrows (`Model/AirportReport.swift`): 29 on the coast and just over the border, every 2 minutes from the U.S. Aviation Weather Center (aviationweather.gov), because Environment Canada's copy of them is marked
  "provided by NAV CANADA. All rights reserved". The box adds ceiling, visibility, altimeter and the METAR as sent. Where a land station stands at an airport, only the airport's arrow shows.
  Settings › Weather: Show Weather, Lighthouses, Buoys, Airports, Land Stations, all on by default, and Coloured Wind Speed, off by default (Sam).
- Helicopter: your blue AS365 icon, track vector, distance rings (automatic or fixed sets) with tags at about 2 o'clock and green arrows, and a magenta course line to the selected ship, which always shows (Sam: pilots switched it off by accident) and is drawn over the other ships and their names, under the selected ship.
- The map opens where the iPad is: where iOS last knew it to be, then the first GPS position, or over YVR when there is neither. Moving the map or picking a ship before that keeps it there.
  Coming back to the app after more than an hour counts as opening it again.
- Locate button in the top bar: follow the helicopter in Track Up (Forward or Centred). Panning stops following.
  The compass button switches between Track Up and North Up. On a map turned by hand it goes to North Up first.
- Everything that floats over the map is Apple's Liquid Glass (iPadOS 26; a drawn look before that): the bars, pills, buttons, pop-ups and gPad.
- Top bar (always there): tail number, COG (°M, then °T), GS (whole numbers) and the locate button. Settings › Helicopter › Tail Number is Automatic, or C-GTVV or C-GTVD by hand. Automatic: the hunter sets it, and without one the last helicopter stays.
  A hunter that gives its tail number (`$PSHOK,GTVV*70` or `$PSHOK,GTVD*62`, over TCP) sets it by itself, and the row then only shows it.
  The plain `$PSHOK*4F` means C-GTVD, whose Pico can't be changed for now (Sam), so C-GTVV's needs the program with its tail number. A pick by hand wins over the plain one until the app is opened again, or until Automatic is picked; with the spare hunter, Automatic makes the app ask again.
  With the spare hunter (`$PSHOK,SPARE*36`) the app asks once, in a row under the Live button, and remembers the answer until another hunter is heard. It can be changed in Settings at any time.
  With a hunter that sends none of these, it stays as picked.
  Tap the tail number to save a time, hold it to see saved times. Settings › Display › Show Clock shows the clock there instead.
- Ship's row (glass, always there with a ship selected; it can't be swiped away): ship's name, Direct-To (a D with an arrow; the straight bearing to the ship, °M), DST (whole numbers from 100 up) and ETE (60 minutes at most, then 60+). The pills line up with the row above: COG over Direct-To, true COG over DST, GS over ETE.
  Settings › Display › Matt's Magenta (off by default) puts a thin outline in the colour of the course line around the Direct-To box.
- Direct-To a pilot station: tap its circle on the map, then the "Direct-To RSZ" button that shows by the finger (gone after 5 seconds; a ship under the finger wins), or search the ship list for its code or place.
  The course line, Direct-To, DST and ETE then go to the middle of the circle, and the second row shows the station with an X. A selected ship keeps its panel. The X, or picking a ship, takes Direct-To back to the ship.
  Only pilot stations, no other places. RSZ, REZ and PTS are estimated positions, see the map above.
- No GPS: after 10 seconds without a position in flight, or 20 parked, a "No GPS" note shows beside the Live pill, every number that needs the position turns
  into a dash, and the helicopter fades without its rings and lines. "Location Off" there opens the iPad's Settings.
  So does "Precise Location Off": iOS then gives a place a few miles wide, so the numbers are dashes too.
- Magnetic headings use the World Magnetic Model 2025 (`WMM.swift`), good until the end of 2029.
- Ships: the newest position wins. Our receiver (AIS, blue chip) has priority unless Cellular AIS (CELL, green chip) is more than 30 seconds fresher.
  Big ships at anchor or stopped stay for at least 30 minutes after they were last heard.
  A ship not heard for 10 minutes is marked as old: it fades with a red dashed ring, on the map, in the list and in the ship panel
  (3, 5 or 10 minutes in Settings › Ships › Mark Ships as Old After).
  When the map moves more than about 50 nm away, the CELL ships left behind stay at their last known position for 5 minutes.
  They're marked as old by the same rule as any other ship. Coming back fetches the newest positions.
  Small boats sitting still are hidden below zoom 12; big ships never are. The selected ship always shows, also when its type is switched off.
  Settings › Ships › Bigger Ship Names (off by default) draws the names at 19 pt instead of 14.
  Settings › Map › Bigger Map Text (off by default) draws the distance rings' tags at 18 pt instead of 12 and the two-finger measure at 19 instead of 13, on two lines; the tags then sit at about half past one.
  The measure's time uses the selected ship's speed while it moves, else Settings › Units › Default Measuring Tool Speed (10 kn to start with).
  The numbers in the top bars and the ship panel are 40 pt, in pills 50 high. The space under the pills is the same in the helicopter's row and the ship's row (8 pt).
- Ship panel: icon, name and an X to close it, then four evenly spaced pills: the age with its source (AIS or CELL), and the ship's HDG and COG (°M) and SOG. Swipe up on it to add true HDG and COG under the magnetic ones;
  swipe down to put them away. Only the X, or picking another ship, deselects the ship: no swipe or tap on the map does.
  Settings › Selected Ship › Always Show True Headings (on by default) keeps the true ones there always; the swipes are for when it is off.
  Settings › Selected Ship (both off by default): Ship Status, and under it the smaller From → To line, show between the name and the X.
  From → To is what the crew typed: "KR PUS – CA VAN" when they gave both ports, only "CA VAN" when they gave one.
  While a ship is at anchor within 500 m of an official anchorage, that line shows the anchorage instead, like "English Bay E04", unless it could be in either of two.
  Under SOG, beside the true pills: the Station button. It lists the pilot stations within 100 nm of the ship, nearest first (up to 200 nm where there is none that near, as in Kitimat).
  Pick one, and the time until the ship is there takes the button's place ("RSZ 42 min", "1 h 25"), with the button's two arrows beside the code; tap it to pick another or None. The app remembers the pick for the last 100 ships.
  The time is the distance along the ways ships really go around the islands (`ship-ways.json`) at the speed the ship is doing now. A dash means it lies still or is heading somewhere else.
  To TAZ from Westridge or an anchorage in Vancouver, and on to REZ and RSZ, it counts on ships slowing down under the bridges and in the turns: `usual-speeds.json` has the usual minutes for each mile,
  from about 115 tanker trips in 2026 (Open Waters AIS, the credit is in the file). A ship faster or slower than usual right now shifts that by 10% at most. From Kitimat to NTS it does the same, from 29 trips of gas carriers by Principe Channel; to TPL ships go by Grenville Channel. All other stations and ways go by the present speed.
  With TAZ picked, an outbound ship that has passed it switches to RSZ by itself, after a minute. No other station does that.
  New stations only need a line in `boarding.json`.
- Ship list: search, sort by Distance, Alphabetical or Recent, and a vessel type filter that is remembered, also after a restart. A search says how many matches are hidden by their type, and a tap shows them.
  The star on a row keeps that ship at the top, in every order and whatever its type, until the star is tapped again, also after a restart and when the ship is out of range: then it shows where it was last heard.
  The list reaches 100 nm around the middle of the map, the map itself stays at 50. The extra ships are downloaded only while the list is open (about 75 KB around Vancouver, again every 2 minutes) and go on the map only when picked.
  From three letters on, a search also asks Open Waters for ships anywhere whose name starts with them, heard in the last 30 days. Those show under "Found Online". The logic is in `ShipList.swift`, without any screen.
- Settings: same groups and defaults as the prototype (your own settings), plus the receiver connection page, Cellular AIS Connection and Messages Received (decoded or raw).
  Restore Default Settings (near the bottom, two taps) puts every setting back except the tail number and API token; saved times stay too.
- gPad (the scratchpad): pencil button on the left under + and − opens a general pad over the lower half of the map (finger or Apple Pencil). A tap on the open map, a swipe down on its top or the pencil closes it; a tap on a ship picks the ship and leaves gPad open.
  Undo takes back the last stroke, erase or clear, Erase shows a circle and removes only what is inside it, Clear takes two taps, and + adds a page (up to 10; arrows turn them, and a page left blank goes away).
  The writing stays until cleared. Off by default: Settings › Display › gPad turns the button on.
- Flight Timer and Log (Settings › Display › Flight Timer and Log, off by default, needs gPad): a switch at gPad's top left between the flight log (Log) and the writing (Write),
  and under the log a row with the local time, an up arrow, a down arrow, Timer and Cooldown. The pencil button opens gPad on the one used last. It works the way Sam logs: one up per engine start, and a down for every landing. Staying running, only the next down is tapped.
  Timer counts the air time: it's started by hand, and a down or another tap pauses it. It also shows small to the right of the pencil on the map, fainter while it's paused and not at all at 0; a tap there pauses it or starts it again. It rolls on through the day; between flights, holding it offers Clear Timer, which puts it back to 0 and leaves the log as it is. Each landing's line gets the minutes of its own leg. Cooldown counts 30 seconds and means shutting down, so an up is next; another tap puts it back to 30 and takes the shutdown back.
  Flight time is from the up to the last down of a start, in tenths of an hour (3 to 8 minutes are 0.1, 9 to 14 are 0.2 and so on); the day's flt adds up the tenths of each start, its air adds up the minutes of every landing and turns them into tenths once. The next button to tap is blue. Up is off until there is a down; an up tapped by mistake is corrected or deleted on its line in the log.
  The log has a line for each landing: up, down, flt, air, landings, hoists (tap + to add one), starts and location, with the day's totals under them, always in local time. A thick line begins a new start.
  A start with one landing has its flt on its line. With more, a line with a circle at each end joins them in the flt column, and what the start adds up to is under a rule. Air is in hours and minutes everywhere but in the day's total. In the location column an arrow goes before each landing. The first line of a start has where it lifted off before the arrow, and the line with its totals has its first lift-off and its last landing. When both don't fit side by side, they're one above the other.
  Location fills in by itself, for an up and a down: a known helipad, the selected ship if the helicopter is on it, a name typed before for that spot (at a helipad too), a known airport, another big ship, or else the coordinates.
  Airports and helipads show their code (CBC7, CYVR), or their name where they have none.
  Tap a line to correct or delete it: the times, the location, the air time, the landings and the hoists. Flt shows there too and follows the up and down. Arrows go to earlier days, and Share sends the day as a table for Numbers or Excel, with the up's location in the last columns. The log stays on the iPad.
- Keep Screen On.
- Diagnostics (Settings › Receiver › AIS Connections › Ship Hunter Connection) shows the name and the code (hardware address) of the Wi-Fi the iPad is on, or says that iPadOS doesn't give it. A test for telling the hunters apart later: the code stays in the app and nothing uses it.
  It needs precise location and the Access Wi-Fi Information capability (`ShipHunter/ShipHunter.entitlements`); with automatic signing Xcode adds that to the App ID by itself.
- A hunter that stops: hunters with the newer Pico program send `$PSHOK` every 2 seconds over TCP, also with no ships around. Once the app has heard it, 30 seconds without anything
  mean the hunter has stopped, so the button goes back to Live CELL (Not Connected without internet) and the app tries the hunter again every few seconds. Older hunters work as before.
- Breadcrumbs (Settings › Breadcrumbs, both off by default):
  - Helicopter (green), with or without a ship selected, by ground speed alone. They start above 5 kn for 5 seconds and pause below 5 kn for 5 seconds. After a landing they go on with the
    next take-off. Each breadcrumb clears after 1, 2, 4 or 6 hours (4 to start with). To clear them early, tap them on the map, then Clear Breadcrumbs, which shows
    for 5 seconds; in flight they go on from there. A ship near the line wins the tap. Positions the iPad only guesses, as indoors, leave none.
    Stored only on the iPad; switching them off erases them.
    With Settings › Helicopter › Gluten-Free on, the setting and its section are called Gluten-Free Breadcrumbs. The line on the map stays the same.
  - Selected ship (light blue), while it's selected: 3, 6, 12, 18 or 24 hours (12 to start with). They start with one Open Waters request per tap
    (a few KB, about 10 for 24 hours), then grow from what the app hears.
    Without internet they only go back to when the app first heard the ship. Kept in memory, not saved.
- Run in Background (Settings › Receiver, off by default): the helicopter's breadcrumbs keep recording and ships from the receiver keep coming in
  while another app is open or the screen is locked. It uses iOS's background location mode with "While Using" permission, so iOS shows its location indicator.
  Cellular AIS always pauses off screen, so it uses no cellular data there. It uses more battery. Swiping the app away stops it.
  When it's off, the app hangs up from the receiver as it leaves the screen, so it doesn't hold one of the 4 connections.

## Not in v0.1 yet (from the prototype)
The other pilot stations, north-coast routes and control zones.

## Before inviting outside testers or releasing publicly
Not needed for internal TestFlight testers (people on the developer team). Apple reviews the app for anyone else.
- **Why it uses background location.** Apple rejects the location background mode in apps without a feature that needs live location in the
  background (guideline 2.5.4). In the review notes, name the helicopter breadcrumbs: they record the path flown while a pilot is in another app.
  Both Helicopter Breadcrumbs and Run in Background are off by default, so tell the reviewer to turn them on.
- **Privacy policy**, linked in App Store Connect and inside the app (5.1.1). Cover that the helicopter's breadcrumbs stay on the iPad, and that Open Waters is asked
  for the area on screen (the map itself is in the app). Fill in App Privacy in App Store Connect to match.
- **Review notes:** the receiver is separate hardware, so attach a video of it connected.

## Project layout
- `ShipHunter/App`: app entry
- `ShipHunter/Model`: settings, ships, navigation maths (distance, bearing, intercept), app state
- `ShipHunter/Services`: receiver (TCP/UDP), AIS NMEA decoder, Cellular AIS feed, GPS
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
| Credit each source used in the view, with its licence link | Each Open Waters answer names its sources and credit lines; each raw sentence names its station in its TAG block (`s:`). The app keeps the `source` with every ship (`Ship.cellSource`) and credits only the sources of CELL ships being shown: the info button on the map (a small dot in the bottom right corner) and a line under the ship list, and the info icon in Settings › About, open **Data Sources**, one row per source with its licence link. Open Waters' licence page allows a labelled Data sources panel that opens from the view. |
| Screenshots keep the credit | The names show on the map for five seconds when the app opens (OpenStreetMap asks for that too), then only the info button does. Put "Ships: Open Waters AIS, map © OpenStreetMap contributors" in the caption of a screenshot that is published. |
| BarentsWatch (NLOD 2.0) must credit both BarentsWatch and the Norwegian Coastal Administration | `CellLicence.complete` adds the Norwegian Coastal Administration if a BarentsWatch credit lacks it. |
| Digitraffic (CC BY 4.0), volunteer receivers (ODbL 1.0) | Credited as above. The app builds no public derivative database, so ODbL share-alike doesn't apply. |
| AISHub: display with credit only, no passing on of messages, positions or tracks | The app only displays ships. It has no export, share, feed or API for ship data (Export Settings holds settings only). |
| aisstream.io: no published terms, shuts down 31 Dec 2026 | Records whose source is `aisstream` are dropped and never shown (`CellLicence.allowed`). |
| No redistribution (feed, API response or download) | None in the app. The token stays on the iPad (Keychain) or in a git-ignored `Secrets.xcconfig`. |
| Indicate changes (e.g. smoothing or interpolating positions) | The app draws each ship where it last reported. It doesn't smooth, interpolate or predict positions. A late AISHub report is ignored rather than moving a ship backwards; nothing is altered. If prediction is ever added, label it on screen. |
| Commercial use needs a paid plan | Sam has the Region plan. |
