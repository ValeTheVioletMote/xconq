(game-module "m8-people"
  (title "M8 People Change Limits Probe")
  (variants (world-seen true) (see-all true) (sequential true)))
(world 10)
(set synthesis-methods '(make-initial-materials))
(set see-all true)
(area 10 10)
(terrain-type plains (char ".") (capacity 16) (people-max 2))
(material-type pop (people 1))
(material-type food (treasury 1) (initial-treasury 5))
(unit-type victim (char "V") (acp-per-turn 1) (speed 0) (hp-max 10) (vision-range 4) (cp 5))
(table unit-storage-x (u* m* 20))
(table terrain-storage-x (plains pop 20) (plains food 20))
(table terrain-initial-supply (plains pop 6) (plains food 4))
(table people-consumption (pop food 1))
(table terrain-consumption (plains food 1))
(table change-on-exhaustion-chance (plains food 0))
(table terrain-exhaustion-type (plains food plains))
(table unit-size-in-terrain (u* t* 1))
(table wrecked-type-if-killed (u* u* -1))
(table people-surrender-chance (victim plains 100))
(table accident-vanish-chance (u* t* 0))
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
(area (people-sides
  (by-char "abc")
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"
  "cccccccccc"))
(set sides-min 2)
(set sides-max 2)
(side 1 (name "One"))
(side 2 (name "Two"))
(victim 3 3 1)
(victim 8 8 2)
