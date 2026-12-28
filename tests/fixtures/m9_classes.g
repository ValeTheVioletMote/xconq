(game-module "m9_classes"
  (title "M9 Classes Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 8)
(set synthesis-methods (make-countries))
(set see-all true)
(set last-turn 10)
(set sides-min 2)
(set sides-max 2)
(area 8 8)
(terrain-type plains (char ".") (capacity 16))
(table mp-to-enter-terrain (u* plains 1))
(table favored-terrain (u* plains 1))
(unit-type scout (char "S") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5) (point-value 1) (possible-sides "alpha") (start-with 1))
(unit-type tank (char "T") (acp-per-turn 1) (speed 50) (hp-max 20) (vision-range 2) (cp 10) (point-value 3) (possible-sides "beta") (start-with 1))
(area (terrain
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"
  "aaaaaaaa"))
(side 1 (name "One") (class "alpha"))
(side 2 (name "Two") (class "beta"))
