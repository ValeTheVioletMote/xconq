(game-module "m6-stack-fire"
  (title "M6 Stack Fire Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type rifle (char "R") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 2) (vision-range 6) (range 8) (range-min 0) (hit-falloff-range 8) (acp-to-fire 1))
(unit-type target (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 2) (vision-range 6))
(table hit-chance (u* u* 100))
(table fire-hit-chance (u* u* 100))
(table fire-damage (u* u* 5))
(table material-to-fire (u* m* 0))
(table consumption-per-fire (u* m* 0))
(table acp-to-be-fired-on (u* u* 0))
(table zoc-range (u* u* 0))
(table countercapture (u* u* 0))
(table move-cost (u* u* 1))
(table mp-to-enter-terrain (u* t* 1))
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
  "aaaaaaaaaaaa"
  ))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(rifle 2 2 1)
(target 2 4 2 (hp 2))
(target 2 4 2 (hp 2))
(target 8 8 2)
(scorekeeper (when after-event) (do last-side-wins))
