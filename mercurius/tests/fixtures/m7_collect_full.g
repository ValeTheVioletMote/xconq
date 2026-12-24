(game-module "m7-collect-full"
  (title "M7 Collect Full Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods '(make-initial-materials))
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(material-type food)
(material-type tools)
(unit-type factory (char "F") (acp-per-turn 9) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (direct-control 1))
(unit-type depot (char "D") (acp-per-turn 0) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (capacity 5) (direct-control 1))
(unit-type scout (char "S") (acp-per-turn 9) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (direct-control 1))
(table unit-storage-x (u* m* 30))
(table unit-initial-supply (u* m* 20))
(table unit-initial-supply add (factory food 30))
(table unit-initial-supply add (depot food 10))
(table terrain-storage-x (plains m* 30))
(table terrain-initial-supply (plains food 10))
(table material-per-production (factory food 5))
(table acp-to-produce (factory food 1))
(table material-to-produce (factory food 1))
(table acp-to-extract (factory food 1))
(table acp-to-unload (u* m* 1))
(table acp-to-load (u* m* 1))
(table material-to-act (u* m* 0))
(area (terrain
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
(factory 3 3 1)
(depot 4 3 1)
(scout 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
