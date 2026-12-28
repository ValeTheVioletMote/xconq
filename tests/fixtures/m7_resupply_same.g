(game-module "m7-resupply-same"
  (title "M7 Resupply Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(material-type food)
(material-type tools)
(unit-type factory (char "F") (acp-per-turn 9) (speed 0) (hp-max 10) (vision-range 4) (cp 5) (capacity 5) (direct-control 1))
(unit-type recruit (char "R") (acp-per-turn 9) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (direct-control 1) (acp-to-load 1) (acp-to-unload 1))
(table unit-storage-x (u* m* 30))
(table unit-initial-supply (u* m* 20))
(table unit-initial-supply add (recruit food 1))
(table out-length (factory food 2))
(table in-length (recruit food 2))
(table material-to-move (recruit food 0))
(table consumption-per-move (recruit food 0))
(table base-consumption (recruit food 0))
(table material-to-act (u* m* 0))
(table can-occupy-incomplete (u* u* 1))
(table acp-to-load (u* m* 1))
(table acp-to-unload (u* m* 1))
(table stack-order (u* 0))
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
(factory 2 2 1)
(recruit 2 2 1)
(recruit 10 10 1)
(recruit 9 9 2)
(scorekeeper (when after-event) (do last-side-wins))
