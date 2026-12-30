# How the map is made

The app draws its own chart from the files in `ShipHunter/Map/Files`, so it works with no internet. Everything here only makes
those files; none of it goes into the app. How the map looks (colours, line widths, what shows at which zoom) is in
`ShipHunter/Map/chart-style.json`, and the day and night colours are in `ShipHunter/Map/Chart.swift`.

| File | What | Made by |
|---|---|---|
| `map-sea.pmtiles` | Seabed shading, zoom 3–10 | `relief.py`, `join_relief.py` |
| `map-land.pmtiles` | Mountain shading, zoom 3–10 | the same two |
| `map-depth.pmtiles` | Depth lines: 5, 10, 20, 30, 50, 100, 150, 200, 300, 400 m, then every 500 m to 3,000 m | `depth_lines.py`, `deep_lines.py`, `line_zooms.py` |
| `map-shade.pmtiles` | Areas shallower than 50 m and than 20 m, for the see-through depth shading | `depth_areas.py` |
| `map-base.pmtiles` | Coastline, lakes, roads, ferries, names | tile-join, from Protomaps' OpenStreetMap tiles |
| `map-towns.pmtiles` | Towns and industrial areas, grey on the night map only, zoom 5–11 | tile-join, from Protomaps' OpenStreetMap tiles |
| `map-marks.pmtiles` | Shipping lanes, buoys, lights, marinas, anchorages, rocks, wrecks, the pilot boarding stations, lighthouse names, more island names around Prince Rupert, and the names of the official ship anchorages | `marks.py`, `coast_guard.py`, `islands.py`, `anchorages.py`, `boarding.py` |
| `map-airspace.pmtiles` | Airspace: control zones, restricted and advisory areas, with their names and heights. Off until it's switched on in Settings › Map | `airspace.py` |
| `../waypoints.json` | Aviation waypoints, with `lane` for those within 1.5 nm of a shipping lane, and two more Sam picked. Off until switched on in Settings › Map | `waypoints.py` |
| `map-symbols*` | Buoy, light, marina, anchor and waypoint symbols (our drawings). Light, rock and wreck symbols also come in a light colour for the night map (`-night`), and yellow buoys at double the detail, because they're drawn bigger | `icons.js` |
| `noto_sans_regular-*.pbf` | Letters for the names | tiles.versatiles.org |

`python3 -I preview.py out.png -123.25 49.29 10.5 0 night` draws the map from the app's own files with the same engine, and says
so if a colour or layer in `Chart.swift` doesn't match `chart-style.json`. Add `airspace`, `waypoints` or `lanewaypoints` at the end to see those too.

## Where the data comes from

| Data | Source | Licence |
|---|---|---|
| Canadian depths, 10 m grid | Natural Resources Canada, Canada West Coast Topo-Bathymetric DEM, version 2: `https://ftp.maps.canada.ca/pub/nrcan_rncan/Topography_Topographie/canada_west_coast_DEM-MNA_cote_ouest_canada/west_coast_dem_v2.zip` | Open Government Licence – Canada: "Contains information licensed under the Open Government Licence – Canada" |
| Washington and southeast Alaska depths | NOAA NCEI topobathy tiles (`noaa_washington.txt`, `noaa_alaska.txt`) | Public domain |
| Mountains, and the deep sea offshore | Terrain Tiles on AWS (`s3.amazonaws.com/elevation-tiles-prod`) | Credit: github.com/tilezen/joerd/blob/master/docs/attribution.md |
| Coastline, roads, names | OpenStreetMap, as cut by Protomaps (`build.protomaps.com`) | ODbL: "© OpenStreetMap contributors" |
| Canadian lights and lit buoys | Canadian Coast Guard, List of Lights, Buoys and Fog Signals, Pacific Coast, 2026 Edition, with the corrections up to Monthly Edition 12/2026: `https://www.notmar.gc.ca/publications/list-lights/pac/pacvolumee.pdf` | [Canadian Coast Guard Open Information Licence](https://www.canada.ca/en/canadian-coast-guard/corporate/publications/open-information-licence.html): "Contains information published by the Canadian Coast Guard and Department of Fisheries and Oceans", and where the original is free |
| Lanes, unlit buoys, U.S. buoys and lights | OpenStreetMap planet file, `seamark:*` tags | ODbL, same credit |
| Lighthouse names (`lighthouses.json`) | Picked from the lists of lighthouses in the Lighthouse Directory (ibiblio.org/lighthouse) and Wikipedia. Positions: the Coast Guard's list in B.C., OpenStreetMap or Wikipedia in the U.S. | Facts only; no text taken |
| Island names within 50 nm of Prince Rupert, B.C. | Natural Resources Canada, Canadian Geographical Names: `https://ftp.maps.canada.ca/pub/nrcan_rncan/vector/geobase_cgn_toponyme/prov_csv_eng/cgn_bc_csv_eng.zip` | Open Government Licence – Canada, same credit as the depths |
| The same in Alaska | U.S. Geological Survey, Geographic Names Information System: `https://prd-tnm.s3.amazonaws.com/StagedProducts/GeographicNames/DomesticNames/DomesticNames_AK_Text.zip` | Public domain |
| Helicopter boarding station NTS (`ShipHunter/Map/boarding.json`) | Pacific Pilotage Authority, Notices to Industry 08/2015, 01/2025 and 03/2025: 54°19.0'N 131°02.5'W, 4.5 nm west of buoy D60. The authority's assignments call it the Northern LNG Tanker Station. No size is published; the 1 nm radius is Sam's pick | |
| Helicopter station Race Rocks South, RSZ (`ShipHunter/Map/boarding.json`) | No position is published. Ours comes from 48°15.6'N 123°34.6'W, the middle of where 11 outbound tankers were in August and September 2026 at the minute their pilots were logged off: times from the Pacific Pilotage Authority's [assignments](https://www.ppa.gc.ca/vessel-movement-data), positions from Open Waters AIS (https://openwaters.io/ais/). Sam says it looks right, and had it moved to the middle of the outbound lane on our map, 0.18 nm south: 48°15'25"N 123°34'38"W. Seven of the 11 were within 0.7 nm of that, the others up to 2.3 nm further east | |
| Helicopter station Race Rocks East, REZ (the same) | The same way: 48°17.5'N 123°28.0'W is the middle of four of the five tankers logged off there from May to September 2026, and the fifth was at Race Rocks South. Sam says it looks fine, and had it moved to the middle of the outbound lane, 0.28 nm northwest: 48°17'38"N 123°28'22"W. The four were within 0.7 nm of that | |
| Helicopter station Tango Alpha, TAZ (the same) | Sam's ForeFlight waypoint, 49.03°N 123.36°W as rounded on its screen, moved 0.10 nm northeast to the middle of the outbound lane on our map as Sam asked: 49°01'52"N 123°21'29"W. That spot rounds to the same two decimals. In 2026, half of 197 tankers were within about 2 nm of it when their pilots were logged off | |
| Helicopter station Patos Island, PTS (the same) | From ship tracks like Race Rocks: the middle of 27 outbound tankers in 2026 was 48°50.2'N 123°00.0'W, but they were strung out along the way (10 within 2 nm). It is also where they cross the line from Point Roberts Light to Alden Point Light, down to which the pilots work (Pacific Pilotage Authority, Notice to Industry 02/2026). The marked outbound lane has a gap there, so Sam picked the middle of the lane drawn straight on across it, 0.23 nm southwest: 48°50'01"N 123°00'12"W | |
| Pilot boat stations (`ShipHunter/Map/boarding.json`) | Canadian Hydrographic Service, Sailing Directions [PAC 200](https://waves-vagues.dfo-mpo.gc.ca/library-bibliotheque/chs-shc-PAC200-eng-202605-41329892.pdf), May 2026, paragraph 173; the editions of January and March 2025 have the same positions. Codes: the pilotage authority's assignments, as for the anchorages. No size is published; the 0.5 nm radius is Sam's pick. The authority's agents' booklet of 2018 has other, older positions | © His Majesty the King in Right of Canada. The book may not be reproduced for commercial purposes without permission. Facts only: five positions and a season, no text or drawings taken |
| The ways ships go (`ShipHunter/Map/ship-ways.json`), for the time to a pilot station; not drawn on the map | Our own: along the middle of the shipping lanes and through the deep water of our own map, from Puget Sound to Kitimat and Prince Rupert, with straight links over open water where the way would otherwise go far around. Ships from Puget Sound and Rosario Strait go by Port Angeles, where they drop their American pilot, as the tracks show. Checked with the tracks of 34 ships from Open Waters AIS (https://openwaters.io/ais/), July to December 2026: 1 to 7% off on average for each station near Vancouver and Victoria. The north coast has only a few tracks to check with; there, the shortest way over water was the check. Ships from Kitimat to TPL go by Grenville Channel, 25 nm shorter. The gas carriers to NTS never do ("notBy" in `boarding.json`): they go by Principe Channel | |
| The purple lines from the helicopter station NTS past Triple Island (TPL) to Prince Rupert (`shipRoutes` in `ShipHunter/Map/chart-style.json`) | Our own: the middle of 95 ship trips in and out from Open Waters AIS (https://openwaters.io/ais/), 25 August to 3 December 2026; it had none there from before late August. It is not on any chart: there are no shipping lanes to Prince Rupert. East of Triple Island ships take two ways, up to 1 nm apart. The line follows the southern one, between buoys D72 and D75, as Sam marked it, and then south of the Kinahan Islands. It stops 0.25 nm before the circles of NTS and TPL (Sam: no line in them). Two shorter lines show the other ways ships take, north of buoy D75 (56 trips) and north of the Kinahan Islands (30 trips). They stay 0.3 nm from the first line (Sam: not connected). A fifth line goes from NTS down Hecate Strait and through Principe Channel to Kitimat: the middle of the gas carriers' tracks, 56 trips or parts of one, August to December 2026. Few ships are heard past Principe Channel, so from about 90 nm out most of it is the middle of the pilots' corridor in the North Coast Waterway Management Guidelines (November 2024), which the few reports there fit within 0.3 nm | |
| The corridor from NTS to Kitimat (`corridor` in `ShipHunter/Map/chart-style.json`) | Traced from the 14 chart pictures in Appendix 2 of the [British Columbia North Coast Waterway Management Guidelines](https://www.notmar.gc.ca/publications/monthly/documents/NorthCoastWaterwayManagementGuidelines_Nov2024.pdf), November 2024. They give no coordinates. Every corner is the middle of the dot drawn there, from the most detailed picture that shows it. Each picture was placed by its own latitude and longitude lines, and by the coast. Corners seen in two pictures agree within 10 to 60 m where both are detailed charts, about 100 m between Anger Island and Nepean Sound, and about 150 m in Hecate Strait. The widths match the printed ones within about 0.05 nm in the channels. It is at least 0.29 nm from land everywhere and never over water under 20 m. Of about 7,600 reports from gas carriers, August to December 2026, at least 93% were inside it on every stretch, leaving out the gap in Wright Sound. Few are heard past Principe Channel. Checked a second way on 28 December 2026, with nothing moved after it: 47 printed distances to shore (within about 150 m of ours in the channels, up to about 350 m in Hecate Strait, one 600 m where the arrow stops short of land), 17 lights in the close-up pictures against the Coast Guard's List of Lights (within about 20 m sideways; north to south only by eye), and 47 headlands against the official electronic charts (about 50 m or less in the close-up pictures; 60 to 220 m in the three overview pictures, whose shifts the shared corners don't bear out). So count on about 50 m in the channels, 100 m from Anger Island to Nepean Sound, and 200 to 350 m in Hecate Strait | |
| Ship anchorages (`ShipHunter/Map/anchorages.json`): Southern Gulf Islands and Constance Bank | Pacific Pilotage Authority, Notices to Industry [03/2023](https://www.ppa.gc.ca/standard/pilotage/2026-06/Notice%20to%20Industry_03-2023_SGI%20Anchorage%20Information.pdf) and [12/2016](https://www.ppa.gc.ca/standard/pilotage/2026-06/Notice%20to%20Industry_2016-12_Constance%20Bank%20Anchorages_%20Updated%2020170203_0.pdf), updated 3 February 2017. The authority's list of notices (ppa.gc.ca/node/178) had nothing newer for them in December 2026 | None given, © Pacific Pilotage Authority. Facts only: names and positions, no text or drawings taken |
| Port of Vancouver: English Bay, Inner Harbour, Indian Arm, Roberts Bank, Sand Heads | Vancouver Fraser Port Authority, [Port Information Guide](https://www.portvancouver.com/sites/default/files/2024-08/2024-01-15-PORT-INFORMATION-GUIDE.pdf), August 2026 (newer than its address says), section 14.6 | © Vancouver Fraser Port Authority, all rights reserved. Facts only, as above |
| Royal Roads | Royal Canadian Navy, [Chart of the Royal Roads Anchorages](https://www.canada.ca/en/navy/corporate/esquimalt-harbour/commercial-vessels/chart-royal-roads-anchorage.html), 26 November 2021 | Crown copyright. Facts only, as above |
| Nanaimo | Nanaimo Port Authority, [Deep-Sea Ship Anchorages](https://npa.ca/harbour-operations/deep-sea-ship-anchorages/). Its other page (deepsea.npa.ca) puts NA3 about 350 m further west; the rest agree. Ships lie at the one used here: worked out from their tracks (Open Waters AIS, https://openwaters.io/ais/), the anchors of 20 stays from January to September 2026 had their middle about 35 m from it, and all 20 were nearer to it than to the other | © Nanaimo Port Authority. Facts only, as above |
| Kitimat | Pacific Pilotage Authority, Notice to Industry [02/2021](https://www.ppa.gc.ca/standard/pilotage/2026-06/Notice%20to%20Industry_02-2021%20Kitimat%20Anchorages%20%28rev%20Aug%2020%202024%29.pdf), revised 20 August 2024. It says the two aren't designated anchorages: ships wait there for a berth | © Pacific Pilotage Authority. Facts only, as above |
| Prince Rupert | Prince Rupert Port Authority, [Port Information Guide](https://www.rupertport.com/wp-content/uploads/2026/01/PIG_Port_Information_Guide_2026.pdf), 15 January 2026, section 7.14. The guide of February 2020 has the same positions. There is no number 1 | © Prince Rupert Port Authority. Facts only, as above |
| The anchorages' codes (E04, VHA, RRA, P08) | Pacific Pilotage Authority: "PPA Short Code" in [BC Locations' Controlling Depths](https://www.ppa.gc.ca/standard/pilotage/2019-07/Web%20Page%20Controlling%20Depths%20and%20Safe%20Operating%20Parameters%20for%20all%20berths%20July%2024%202019.pdf), 24 July 2019, checked against the [assignments](https://www.ppa.gc.ca/vessel-movement-data) of 2023 to 2025. Constance Bank keeps the names of its notice (CB1); that list has COB1. Sand Heads is only S there | © Pacific Pilotage Authority. Facts only, as above |
| Airspace in Canada | Transport Canada, [Designated Airspace Handbook](https://www.navcanada.ca/en/dah20261224.pdf), TP 1820, issue 325, in effect from 24 December 2026 | © His Majesty the King in Right of Canada, published by NAV CANADA, whose [terms](https://www.navcanada.ca/en/terms-of-use.aspx) allow free non-commercial use with credit and forbid commercial redistribution |
| Airspace in the U.S. | FAA, 28-day subscription of 24 December 2026: `https://nfdc.faa.gov/webContent/28DaySub/2026-12-24/class_airspace_shape_files.zip` and `aixm5.0.zip` (in it `SaaSubscriberFile.zip`, in that `Saa_Sub_File.zip`) | Public domain |
| Aviation waypoints (`vfr_checkpoints.kml`) | Sam's file "Vancouver VFR Checkpoints", 27 December 2026, 132 points. It doesn't say where it comes from, and the positions weren't checked against a published list | |
| Letters | Noto Sans | SIL Open Font License |
| Airports and helipads the flight log knows, by code or name (`ShipHunter/Map/landing-places.json`, not on the map) | [OurAirports](https://github.com/davidmegginson/ourairports-data), 26 December 2026 | Public domain. Not checked one by one |

The credits are inside the map files, and in `Chart.swift` (`credits` and `sources`), which the info button on the map and Settings › About show. Change both.

Canadian depths are measured from chart datum. The U.S. ones are measured from NAVD88, about a metre away from it, and aren't
corrected, so U.S. lines sit a little off. The app isn't a navigation chart, and the 5 m line least of all.

## Making the files again

It needs about 30 GB of disk, GDAL, tippecanoe 2.49, osmium, the pmtiles tool, Node with `sharp`, and Python with rasterio, scipy,
contourpy, shapely, pyproj, requests and Pillow. The scripts work in `/tmp/dem`, `/tmp/us`, `/tmp/terr`, `/tmp/lines`, `/tmp/osm`,
`/tmp/pm` and `/tmp/out`. `seabed.sh` and the commands below collect what was run step by step; they haven't been run again from start to end.

1. **Seabed.** Fetch the DEM with `download.py`, unzip it into `/tmp/dem`, then run `seabed.sh`.
2. **Land.** `python3 -I terr.py 11 -136.1 46.5 -121.6 57.1 /tmp/terr/z11.tif`, then
   `python3 -I terr.py 7 -175 28 -95 72 /tmp/terr/wide7.tif`, then `python3 -I base11.py` (fills the holes far offshore).
3. **Shading.** `python3 -I relief.py bc /tmp/out/bc`, `python3 -I relief.py wide /tmp/out/wide`, `python3 -I join_relief.py`.
4. **Depth lines** (about 8 minutes on 4 cores).
   ```
   python3 -I depth_lines.py /tmp/dem/all.vrt /tmp/lines/fine.geojsonl
   python3 -I deep_lines.py
   python3 -I line_zooms.py /tmp/lines/fine.geojsonl /tmp/lines/deep.geojsonl > /tmp/lines/all.geojsonl
   tippecanoe -q -f -o /tmp/out/depth.pmtiles -n "Depth lines" -A '<credit>' -l depth -Z5 -z12 -S3 -pS -pf -pk -J depth_filter.json /tmp/lines/all.geojsonl
   ```
   The depth shading comes from the same grid (about 8 minutes):
   ```
   python3 -I depth_areas.py /tmp/dem/all.vrt /tmp/lines/areas.geojsonl
   tippecanoe -q -f -o /tmp/out/map-shade.pmtiles -n "Depth areas" -A '<credit>' -l shade -Z4 -z12 -S4 -pS -pf -pk /tmp/lines/areas.geojsonl
   ```
   Small shoals under 20 m are shaded from 1,500 m2 up, also where the depth lines leave out so short a ring. Water without a depth
   survey, and rivers, have no shading.
   The zoom each line starts at goes in as `mz` and through `depth_filter.json`. tippecanoe's own per-line `minzoom` lost most lines.
5. **Coast, roads and names.** Cut the coast and the wider view out of a Protomaps build with `pmtiles extract`
   (`--bbox=-136,46.5,-122,57 --maxzoom=13` and `--bbox=-175,28,-95,72 --maxzoom=6`). Keep the layers earth, water, roads and places, with
   `tile-join -J base_filter.json -y kind -y kind_detail -y name -y name:en -y min_zoom -y population_rank`, and join the two at zoom 7.
   The towns for the night map come from the same build (cut on 27 December 2026):
   ```
   pmtiles extract https://build.protomaps.com/20261227.pmtiles bc.pmtiles --bbox=-136,46.5,-122,57 --minzoom=5 --maxzoom=11
   tile-join -q -f -pk -o map-towns.pmtiles -n Towns -A '<credit>' -l landuse -J towns_filter.json -X bc.pmtiles
   ```
6. **Lanes and buoys.** Stream the planet through osmium, so the 97 GB file never touches the disk:
   ```
   python3 -I download.py <planet.osm.pbf> - | osmium extract -s simple -b -136,46.5,-122,57 -F pbf - -o bc.osm.pbf
   osmium tags-filter -o sm.osm.pbf bc.osm.pbf nwr/seamark:type nwr/leisure=marina
   osmium export -c osm_export.json -f geojsonseq -x print_record_separator=false -o sm.geojsonl sm.osm.pbf
   python3 -I marks.py sm.geojsonl marks.geojsonl combos.json
   tippecanoe -q -f -o /tmp/out/marks.pmtiles -A '<credit>' -l marks -Z4 -z12 -r1 -pf -pk -pS marks.geojsonl
   node icons.js combos.json symbols
   ```
7. **Coast Guard lights and lit buoys.** Download the list above, then
   ```
   python3 -I coast_guard.py pacvolumee.pdf /tmp/out/marks.pmtiles map-marks.pmtiles
   ```
   It also takes the app's own `map-marks.pmtiles`, so a newer list can go in without steps 1 to 6. The Coast Guard corrects the list
   every month; change the date in the credit in `Chart.swift` with it. Left out: lakes inland, and the three virtual (AIS only) aids.
   The list has no unlit buoys, day beacons or anchorages.
   It also names the lighthouses in `lighthouses.json` (coastal B.C., Washington, and Alaska within 100 nm of Prince Rupert). A lighthouse
   with a `light` in that file is one the map lacks: it is added, as a light of that colour, or as a tower without one if `light` is null.
8. **Island names around Prince Rupert.** Download and unzip the two name lists above, then
   ```
   python3 -I islands.py cgn_bc_csv_eng.csv DomesticNames_AK.txt map-base.pmtiles map-marks.pmtiles new-map-marks.pmtiles
   ```
   This also takes the app's own files.
9. **Ship anchorages.** Change `ShipHunter/Map/anchorages.json` if a list has changed (the ship panel's "English Bay E04" follows by itself), then
   ```
   python3 -I anchorages.py map-marks.pmtiles new-map-marks.pmtiles
   ```
   OpenStreetMap's anchorages near an official one go. The U.S. and small boats' bays have only those, without names.
10. **Pilot boarding stations.** Change `ShipHunter/Map/boarding.json` if the Sailing Directions have changed or a real position for RSZ, REZ or PTS turns up, then
   ```
   python3 -I boarding.py map-marks.pmtiles new-map-marks.pmtiles
   ```
   Steps 7 to 10 can be run again in any order.
11. **Airspace.** A new handbook comes every 56 days, the next on 18 February 2027; its address has its date, and the FAA's addresses have the same one.
   Download and unzip the three files above, then
   ```
   python3 -I airspace.py dah20261224.pdf <unzipped class_airspace_shape_files> <unzipped Saa_Sub_File> map-airspace.pmtiles airspace.geojson
   ```
   It needs pdftotext and pyshp besides shapely, pyproj and tippecanoe, and says so when an arc, a border point or a text doesn't fit. Then change the
   date in the credits in `Chart.swift`. The airspace is for reference only (Sam), so the app doesn't say when a newer handbook is out.
   The map gets what starts at the ground, and every layer of a control zone, but not CYR104 Esquimalt and CYA102 Black Rock (`hidden` in the script), which Sam took out.
   The text of a restricted or advisory area stays inside its lines, also when the map is turned: the script works out its lines, its place and the zoom it starts at
   (`from`; before that only the code shows, until `until`) from the letter sizes in `chart-style.json`. When those change, change `size` and `SMALL` in the script too and run it again.
   The GeoJSON (optional) also has the terminal control areas and
   the areas higher up. Left out of both: the handbook's section 6 (closed to drones only, such as CFB Esquimalt and some prisons), Class E above the ground (transition areas and control area extensions), airways, the interior of B.C.,
   and two U.S. areas far inland (Okanogan B and R-6714H Yakima).
12. **Aviation waypoints.** For a newer list, replace `vfr_checkpoints.kml`, then
   ```
   python3 -I waypoints.py vfr_checkpoints.kml
   ```
   It keeps what is over water, on an island, or on the shore: within 0.5 nm of the sea on the mainland or Vancouver Island. Richmond and Sea Island count as mainland.
   91 Interchange is that close too, but it is a road junction, so it is left out by name (`INLAND`). It prints each distance to the edge of the nearest lane;
   1.5 nm after rounding to a tenth still counts as near. Terra-Nova and Garry Point are further out and go with them by name (`LANE_TOO`). Run it again when the lanes on the map change.

In `map-marks.pmtiles`, a buoy's `name` is what is painted on it (TA) and `place` is where it is (Roberts Bank). Weather buoys have
their place as the name. An official anchorage has the pilots' code as its `name`; the others have none. The layers `lightsNight` and `hazardsNight` in `chart-style.json` are copies of `lights` and `hazards` for the night map: change their
filters and zooms together.

The flight log's airports and helipads aren't part of the map. For a newer list, download `airports.csv` from the address in `places.py`, then run
`python3 -I places.py airports.csv`. Shorter names for the ones used most are in that file.
