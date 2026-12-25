(game-module "m10-weather-fog"
  (title "M10 Weather Fog Canary")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12 (day-length 12) (year-length 12) (axial-tilt 10))
(set synthesis-methods nil)
(set see-weather-always false)
(set initial-year-part 5)
(set temperature-moderation-range 1)
(set temperature-floor-elevation 10)
(set temperature-floor -5)
(set wind-mix-range 1)
(area 12 12 (latitude 2)
  (temperature-year-cycle (
    ((3 3) (0 -10) (6 10) (11 0))
    ((9 9) (0 0) (6 20) (11 5))
    ((6 6) (0 5) (6 15) (11 8))
  )))
(terrain-type plains (char ".")
  (capacity 16) (elevation-min 0) (elevation-max 0)
  (temperature-min -20) (temperature-max 30) (temperature-average 10)
  (temperature-variability 15)
  (clouds-min 0) (clouds-max 3)
  (wind-force-min 1) (wind-force-max 3) (wind-force-average 2)
  (wind-force-variability 50) (wind-variability 50))
(terrain-type hill (char "^")
  (capacity 16) (elevation-min 5) (elevation-max 5)
  (temperature-min -20) (temperature-max 20) (temperature-average 4)
  (temperature-variability 20)
  (clouds-min 0) (clouds-max 2)
  (wind-force-min 1) (wind-force-max 4) (wind-force-average 3)
  (wind-force-variability 60) (wind-variability 40))
(material-type pop (people 1))
(unit-type marker (char "M") (acp-per-turn 1) (speed 0) (hp-max 5) (vision-range 1) (cp 1))
(unit-type hidden (char "H") (acp-per-turn 1) (speed 0) (hp-max 5) (vision-range 1) (cp 1))
(table terrain-storage-x (plains pop 20) (hill pop 20))
(table see-material-always (plains pop 0) (hill pop 0))
(table see-weather-always (u* t* 0))
(table mp-to-enter-terrain (marker plains 1) (marker hill 1) (hidden plains 1) (hidden hill 1))
(table zoc-range (u* u* -1))
(area (terrain
  "aaaaaaaaaaaa"
  "aabaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaabbaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "abbaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaabbaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"))
(area (material pop
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"
  "aaaaaaaaaaaa"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(marker 3 3 1)
(hidden 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
