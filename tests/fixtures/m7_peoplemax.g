(game-module "m7-peoplemax"
  (title "M7 People Limits Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods '(make-initial-materials))
(set see-all true)
(area 12 12)
(terrain-type plains (char "+") (capacity 16) (people-max 2))
(material-type pop (people 1))
(material-type food (treasury 1) (initial-treasury 5))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 5) (cp 5))
(table unit-storage-x (u* m* 20))
(table terrain-storage-x (plains pop 20) (plains food 20))
(table terrain-initial-supply (plains pop 6) (plains food 4))
(table people-consumption (pop food 1))
(table terrain-consumption (plains food 1))
(table change-on-exhaustion-chance (plains food 0))
(table terrain-exhaustion-type (plains food plains))
(table unit-size-in-terrain (u* t* 1))
(table wrecked-type-if-killed (u* u* -1))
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
(scout 2 2 1)
(scout 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
