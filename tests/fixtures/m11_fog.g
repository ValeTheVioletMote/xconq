(game-module "m11-fog"
  (title "M11 AI Fog Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(set see-all false)
(set last-turn 20)
(set sides-min 2)
(set sides-max 2)
(area 10 10)
(terrain-type plains (char "+") (capacity 16))
(unit-type hunter (char "H") (acp-per-turn 5) (speed 100) (move-range 1) (hp-max 10) (vision-range 1) (attack 4) (defend 2) (ai-tactical-range 10) (ai-enemy-alert-range 3) (cp 5) (point-value 1))
(unit-type prey (char "P") (acp-per-turn 5) (speed 100) (move-range 1) (hp-max 10) (vision-range 1) (cp 5) (point-value 1))
(table hit-chance (u* u* 100))
(table damage (u* u* 4))
(table attack-range (u* u* 1))
(table capture-chance (u* u* 0))
(table acp-to-attack (u* u* 1))
(table acp-to-fire (u* u* 0))
(table mp-to-enter-terrain (u* plains 1))
(table move-cost (u* u* 1))
(table mp-to-enter-own (u* u* 1))
(table zoc-range (u* u* -1))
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
(side 1 (name "One"))
(side 2 (name "Two"))
(hunter 2 2 1)
(prey 6 2 2)
(prey 2 8 2)
(scorekeeper (when after-event) (do last-side-wins))
