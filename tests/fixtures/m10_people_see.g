(game-module "m10-people-see"
  (title "M10 People See Chance Probe")
  (variants (world-seen false) (see-all false) (sequential true)))
(world 10)
(set synthesis-methods nil)
(area 10 10)
(terrain-type plains (char "+") (capacity 4))
(material-type pop (people 1))
(material-type gold)
(unit-type scout (char "S") (acp-per-turn 5) (speed 100) (hp-max 5) (vision-range 0))
(unit-type hidden (char "H") (acp-per-turn 5) (speed 100) (hp-max 5) (vision-range 0))
(table mp-to-enter-terrain (u* plains 1))
(table zoc-range (u* u* -1))
(table people-see-chance (hidden pop 50))
(table see-chance (u* u* 0))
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
(area (material pop
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaabaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  "aaaaaaaaaa"
  ))
(area (people-sides
  (by-char "0abcdefghijklmnopqrstuvwyzABCDEFGHIJKLMNOPQRSTUVWYZ!@#$%^&()X")
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXaXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  "XXXXXXXXXX"
  ))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(scout 2 2 1)
(hidden 7 7 2)
(scorekeeper (when after-event) (do last-side-wins))
