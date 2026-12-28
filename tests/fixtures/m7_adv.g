(game-module "m7-adv"
  (title "M7 Advanced Economy Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods '(make-initial-materials))
(set see-all true)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(terrain-type desert (char "d") (capacity 16))
(material-type food (treasury 1) (initial-treasury 5))
(material-type goods (treasury 1) (initial-treasury 0))
(material-type pop (people 1))
(unit-type city (char "C") (acp-per-turn 0) (speed 0) (hp-max 10) (cp 5) (vision-range 4) (advanced 1) (reach 1) (size-min 1) (size-max 3) (use-own-cell 1))
(table unit-storage-x (city food 10) (city goods 10) (city pop 5))
(table unit-initial-supply (city food 5) (city goods 0))
(table unit-consumption-per-size (city food 1))
(table unit-consumption-to-grow (city food 2))
(table gives-to-treasury (city food 1) (city goods 1))
(table production-from-terrain (plains food 2))
(table conversion (food goods 1))
(table conversion-default (food food 0) (food goods 100))
(table people-consumption (pop food 1))
(table people-production (pop goods 1))
(table terrain-consumption (plains food 2))
(table change-on-exhaustion-chance (plains food 100))
(table terrain-exhaustion-type (plains food desert))
(table terrain-storage-x (plains food 20) (plains goods 20) (plains pop 10) (desert food 20) (desert goods 20) (desert pop 10))
(table terrain-initial-supply (plains food 2) (plains goods 0) (plains pop 3) (desert food 1) (desert goods 0) (desert pop 1))
(table unit-size-in-terrain (city t* 1))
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
(city 2 2 1 (size 1))
(city 8 8 2 (size 2))
(scorekeeper (when after-event) (do last-side-wins))
