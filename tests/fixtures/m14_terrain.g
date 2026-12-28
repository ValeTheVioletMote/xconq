(game-module "m14-terrain"
  (title "M14 Terrain Action Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 16))
(terrain-type hills (char "^") (capacity 16))
(terrain-type road (char "=") (subtype connection) (capacity 16))
(terrain-type river (char "~") (subtype border) (capacity 16))
(terrain-type mud (char "m") (subtype coating) (capacity 16))
(unit-type engineer (char "E") (acp-per-turn 12) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(unit-type novice (char "N") (acp-per-turn 12) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(unit-type weak (char "W") (acp-per-turn 1) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(unit-type civilian (char "C") (acp-per-turn 4) (speed 0) (hp-max 10)
  (vision-range 4) (cp 5) (direct-control 1))
(material-type stone (treasury 1) (initial-treasury 5))
(table acp-to-add-terrain
  (engineer hills 2) (engineer road 1) (engineer river 1) (engineer mud 2)
  (novice road 1) (novice river 1) (novice hills 2) (novice mud 2)
  (weak road 1))
(table acp-to-remove-terrain
  (engineer plains 2) (engineer hills 1) (engineer road 1)
  (engineer river 1) (engineer mud 1) (engineer road 1)
  (novice road 1) (novice river 1) (novice plains 1) (novice hills 1) (novice mud 1)
  (weak road 1))
(table alter-terrain-range (engineer t* 2) (novice t* 2) (weak t* 2))
(table material-to-add-terrain (engineer stone 1) (novice stone 0) (weak stone 1))
(table material-to-remove-terrain (engineer stone 1) (novice stone 0) (weak stone 1))
(table consumption-per-add-terrain
  (hills stone 3) (road stone 2) (river stone 1) (mud stone 1))
(table material-per-remove-terrain
  (plains stone 5) (hills stone 1) (road stone 2) (river stone 1) (mud stone 2))
(table coating-depth-max (hills mud 2) (plains mud 2) (mud hills 5) (mud plains 5))
(table coating-depth-min (hills mud 1) (plains mud 1) (mud hills 1) (mud plains 1))
(table unit-storage-x (engineer stone 10) (novice stone 4) (weak stone 4))
(table unit-initial-supply (engineer stone 6) (novice stone 0) (weak stone 2))
(table takes-from-treasury (novice stone 1))
(table consumption-per-add-terrain add (mud stone 1))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(engineer 4 4 1)
(novice 4 7 1)
(weak 7 7 1)
(civilian 7 4 1)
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
