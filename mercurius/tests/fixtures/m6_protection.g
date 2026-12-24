(game-module "m6-protection"
  (title "M6 Protection Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type rifle (char "R") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 2) (vision-range 6) (range 8) (range-min 0) (hit-falloff-range 8) (acp-to-fire 1))
(unit-type target (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 2) (vision-range 6))
(unit-type helper (char "H") (acp-per-turn 0) (speed 0) (hp-max 10) (attack 0) (defend 2) (vision-range 0))
(unit-type guard (char "G") (acp-per-turn 0) (speed 0) (hp-max 10) (attack 0) (defend 2) (vision-range 0))
(unit-type barge (char "B") (acp-per-turn 0) (speed 0) (hp-max 10) (attack 0) (defend 2) (capacity 2) (vision-range 0))
(table hit-chance (u* u* 100))
(table fire-hit-chance (u* u* 100))
(table fire-damage (u* u* 5))
(table material-to-fire (u* m* 0))
(table consumption-per-fire (u* m* 0))
(table protection (u* u* 100))
(table protection (target barge) 50)
(table protection (barge target) 50)
(table stack-protection (u* u* 100))
(table stack-protection (helper target) 50)
(table cellwide-protection-against (u* u* 100))
(table cellwide-protection-for (u* u* 100))
(table cellwide-protection-against (guard rifle) 50)
(table cellwide-protection-for (guard target) 50)
(table occupant-escape-chance (u* u* 0))
(table countercapture (u* u* 0))
(table zoc-range (u* u* 0))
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
(rifle 2 2 1)
(barge 2 4 2)
(target 2 4 2 (in 2))
(rifle 6 2 1)
(target 6 4 2)
(helper 6 4 2)
(rifle 10 2 1)
(target 10 4 2)
(guard 10 4 2)
(scorekeeper (when after-event) (do last-side-wins))
