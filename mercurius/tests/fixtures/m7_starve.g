(game-module "m7-starve"
  (title "M7 Starvation Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods '(make-initial-materials))
(set see-all true)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(material-type food (treasury 1) (initial-treasury 4))
(unit-type grunt (char "G") (acp-per-turn 1) (speed 0) (hp-max 1) (cp 5) (vision-range 4))
(table unit-storage-x (grunt food 5))
(table unit-initial-supply (grunt food 0))
(table base-consumption (grunt food 1))
(table hp-per-starve (grunt food 100))
(table takes-from-treasury (grunt food 1))
(table gives-to-treasury (grunt food 1))
(table wrecked-type-if-killed (u* u* -1))
(table unit-size-in-terrain (grunt t* 1))
(area (terrain
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"
  "++++++++++++"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(grunt 2 2 1)
(grunt 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
