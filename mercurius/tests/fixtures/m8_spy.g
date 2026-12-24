(game-module "m8-spy"
  (title "M8 Spy Probe")
  (variants (sequential true)))
(world 10)
(set synthesis-methods nil)
(set see-all false)
(set see-terrain-always false)
(area 10 10)
(terrain-type plains (char ".") (capacity 16))
(unit-type agent (char "A") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 4) (cp 5)
  (spy-chance 10000) (spy-range 2))
(unit-type target (char "T") (acp-per-turn 1) (speed 100) (hp-max 10) (vision-range 3) (cp 5)
  (cp-attrition 5000))
(table spy-quality (agent target 50))
(table spy-track-chance (agent target 50))
(table mp-to-enter-terrain (agent plains 1) (target plains 1))
(table accident-vanish-chance (agent plains 0))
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
(side 1 (name "One"))
(side 2 (name "Two"))
(agent 3 3 1)
(target 4 4 2 (cp 2))
(target 7 7 2 (cp 2))
(agent 8 2 2)
