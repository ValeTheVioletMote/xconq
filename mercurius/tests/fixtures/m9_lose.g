(game-module "m9_lose"
  (title "M9 Lose Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods nil)
(set see-all true)
(set last-turn 10)
(set sides-min 2)
(set sides-max 2)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1))
(table mp-to-enter-terrain (u* plains 1))
(area (terrain
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"))
(scorekeeper 1
  (title "Beta loses")
  (when after-turn 1)
  (applies-to "beta")
  (do lose))
(side 1 (name "One") (class "alpha"))
(side 2 (name "Two") (class "beta") (controlled-by 1))
(scout 2 2 1)
(scout 5 5 2)
