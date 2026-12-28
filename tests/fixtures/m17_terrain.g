(game-module "m17-terrain"
  (title "M17 Terrain Action UI Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 16) (temperature-min -50) (temperature-max 50))
(terrain-type hills (char "^") (capacity 16))
(terrain-type road (char "=") (subtype connection) (capacity 16))
(terrain-type river (char "~") (subtype border) (capacity 16))
(terrain-type mud (char "m") (subtype coating) (capacity 16))
(unit-type engineer (char "E") (acp-per-turn 12) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(unit-type civilian (char "C") (acp-per-turn 4) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(material-type stone (treasury 1) (initial-treasury 5))
(table acp-to-add-terrain
  (engineer hills 2) (engineer road 1) (engineer river 1) (engineer mud 2))
(table acp-to-remove-terrain
  (engineer plains 2) (engineer hills 1) (engineer road 1)
  (engineer river 1) (engineer mud 1))
(table alter-terrain-range (engineer t* 2))
(table material-to-add-terrain (engineer stone 1))
(table material-to-remove-terrain (engineer stone 1))
(table consumption-per-add-terrain
  (hills stone 3) (road stone 2) (river stone 1) (mud stone 1))
(table material-per-remove-terrain
  (plains stone 5) (hills stone 1) (road stone 2) (river stone 1) (mud stone 2))
(table coating-depth-max (hills mud 2) (plains mud 2) (mud hills 5) (mud plains 5))
(table coating-depth-min (hills mud 1) (plains mud 1) (mud hills 1) (mud plains 1))
(table unit-storage-x (engineer stone 10))
(table unit-initial-supply (engineer stone 6))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(engineer 4 4 1)
(civilian 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
(area (terrain
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
(area (aux-terrain mud
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"))
