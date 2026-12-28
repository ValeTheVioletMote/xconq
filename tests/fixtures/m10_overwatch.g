(game-module "m10-overwatch"
  (title "M10 Overwatch Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type guard (char "G") (acp-per-turn 5) (speed 0) (hp-max 10) (attack 0) (defend 2) (vision-range 6) (range 4) (range-min 0) (acp-to-fire 1))
(unit-type raider (char "R") (acp-per-turn 5) (move-range 3) (speed 100) (hp-max 10) (attack 0) (defend 2) (vision-range 3))
(table hit-chance (u* u* 100))
(table fire-hit-chance (u* u* 100))
(table fire-damage (u* u* 3))
(table material-to-fire (u* m* 0))
(table consumption-per-fire (u* m* 0))
(table countercapture (u* u* 0))
(table see-chance (u* u* 100))
(table mp-to-enter-terrain (raider plains 1)) (table mp-to-leave-terrain (raider plains 1))
(table zoc-range (u* u* -1))
(table zoo-range (guard raider 3))
(table zoo-range-min (guard raider 0))
(table acp-for-overwatch (guard raider 1))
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
(guard 4 4 1)
(raider 6 6 2)
(scorekeeper (when after-event) (do last-side-wins))
