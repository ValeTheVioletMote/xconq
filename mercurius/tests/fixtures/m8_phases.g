(game-module "m8-phases"
  (title "M8 CP Tooling Leakage Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods nil)
(set see-all true)
(area 10 10)
(terrain-type plains (char ".") (capacity 16))
(unit-type builder (char "B") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5)
  (cp-attrition 10000))
(unit-type worker (char "W") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5))
(unit-type veteran (char "V") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5)
  (tech-leakage 150) (tech-max 10))
(table tp-attrition (worker builder 150) (worker worker 250))
(table accident-vanish-chance (u* t* 0))
(table wrecked-type-if-killed (u* u* -1))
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
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One") (tech (veteran 0)))
(side 2 (name "Two") (tech (veteran 4)))
(builder 2 2 1 (cp 2))
(worker 4 4 1 (tp (builder 6) (worker 4)))
(veteran 6 6 1)
(veteran 8 8 2)
