(game-module "m11-defense"
  (title "M11 Defensive Reaction Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 12)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 20)
(set sides-min 2)
(set sides-max 2)
(area 12 12)
(terrain-type plains (char "+") (capacity 16))
(unit-type raider (char "R") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 2) (defend 1) (vision-range 6) (range 6) (range-min 0) (hit-falloff-range 6))
(unit-type target (char "T") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 1) (vision-range 6) (capacity 2))
(unit-type bodyguard (char "B") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 1) (vision-range 6))
(unit-type neighbor (char "N") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 1) (vision-range 6))
(unit-type cellguard (char "G") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 1) (vision-range 6))
(unit-type aaaguard (char "A") (acp-per-turn 5) (speed 100) (hp-max 10) (attack 0) (defend 1) (vision-range 6))
(unit-type crewer (char "C") (acp-per-turn 5) (speed 100) (hp-max 5) (attack 0) (defend 1) (vision-range 6))
(table hit-chance (u* u* 100))
(table damage (u* u* 0) (raider raider 5))
(table fire-hit-chance (u* u* 100))
(table fire-damage (u* u* 0) (raider crewer 5))
(table capture-chance (u* u* 100))
(table acp-to-capture (u* u* 1))
(table acp-to-attack (u* u* 1))
(table acp-to-fire (u* u* 1))
(table protection (u* u* 100) (bodyguard target 50))
(table stack-protection (u* u* 100) (neighbor target 50))
(table cellwide-protection-for (u* u* 100) (cellguard target 50))
(table cellwide-protection-against (u* u* 100) (aaaguard raider 50))
(table mp-to-enter-terrain (u* plains 1))
(table move-cost (u* u* 1))
(table mp-to-enter-own (u* u* 1))
(table zoc-range (u* u* -1))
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
(side 1 (name "One"))
(side 2 (name "Two"))
(raider 1 1 1)
(target 2 2 2)
(bodyguard 2 2 2 (in 2))
(target 4 2 2)
(neighbor 4 2 2)
(target 6 2 2)
(cellguard 6 2 2)
(target 8 2 2)
(aaaguard 8 2 2)
(target 10 2 2)
(crewer 10 2 2 (in 10))
(target 6 4 2)
(scorekeeper (when after-event) (do last-side-wins))
