(game-module "m11-resign"
  (title "M11 Resignation Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set ai-may-resign 1)
(set last-turn 50)
(set sides-min 3)
(set sides-max 3)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(unit-type horde (char "H") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(unit-type ally (char "A") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(table mp-to-enter-terrain (u* plains 1))
(table zoc-range (u* u* -1))
(area (terrain
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"))
(side 1 (name "One"))
(side 2 (name "Two"))
(side 3 (name "Three"))
(scout 2 2 1)
(horde 5 5 2)
(ally 3 3 3)
(scorekeeper 1 (when after-turn) (do last-side-wins))
