// PuyatLines.swift: the random grey line under the status in Dilat's menu.
//
// Edit these freely. One line per string, keep each under about 50 characters so the menu
// stays narrow, then run build.sh. A line is never shown twice in a row. test.sh checks that there
// are at least 25 lines in total, that none is empty and that none appears twice.
//
// Which list is used:
//   puyatLinesAnytime        any time of day
//   puyatLinesWhileAwake     only while Dilat is keeping the Mac awake
//   puyatLinesWhileOff       only while Dilat is off
//   puyatLinesAfterMidnight  mixed in between 12:00 AM and 4:59 AM
//   puyatLinesMorning        mixed in between 5:00 AM and 8:59 AM

let puyatLinesAnytime: [String] = [
    "Isa pa, last na 'to.",
    "Mamaya na matulog.",
    "Kape muna.",
    "5 minutes pa, promise.",
    "Sino'ng puyat? Ako.",
    "Tulog is for the weak… joke lang, matulog ka.",
    "Antok? Di ko kilala 'yan.",
    "Deadline muna bago kama.",
    "Puyat is life.",
    "Eyebags are forever.",
    "Tulog? Sa weekend na lang.",
    "Konti na lang, matatapos na 'to.",
    "Sabi ko maaga akong matutulog. Sabi ko lang.",
    "Hindi ako puyat, nocturnal lang.",
    "Laban lang, kahit antok.",
    "Kape pa more.",
    "Pikit lang saglit… uy, 'wag!",
    "Team Puyat, present!",
    "Mata ko, 'wag kang bibitaw.",
    "Save muna bago umidlip.",
    "Walang tulugan!",
    "Kaya pa 'to. Kaya pa.",
    "Tubig din, hindi puro kape.",
    "Antok na ang mata, gising pa ang utak.",
    "Next episode? Sige, isa pa.",
    "Mulat na mulat, parang kuwago.",
    "Stretch muna, kanina ka pa nakaupo.",
    "Dilat na dilat pa rin.",
    "Ang eyebags, medalya ng masipag.",
    "Hikab lang 'yan, hindi pa antok.",
]

let puyatLinesWhileAwake: [String] = [
    "Gising pa si Mac, gising pa rin ako.",
    "Barako mode: ON.",
    "Bawal matulog ang screen. Utos ni boss.",
    "Naka-dilat si Mac para sa'yo.",
    "Si Mac, puyat din. Damay-damay na 'to.",
    "Walang pipikit hangga't hindi tapos.",
]

let puyatLinesWhileOff: [String] = [
    "Pahinga muna si Mac.",
    "Tulog na si Mac. Ikaw, kailan?",
    "Naka-off ako. Pwede nang humikab.",
    "Pindot lang kung ayaw mo pang matulog.",
    "Antok na si Mac. Ikaw rin, 'di ba?",
]

let puyatLinesAfterMidnight: [String] = [
    "Hatinggabi na, gising ka pa?",
    "Hatinggabi na! Tulog na, uy.",
    "Lampas hatinggabi na. Bukas naman ulit.",
    "Alas-dose na, Cinderella. Uwi na sa kama.",
    "Madaling-araw na. Tilaok na lang ang kulang.",
    "Hatinggabi na, pero sige, isa pa.",
    "Tahimik na ang lahat. Ikaw na lang ang gising.",
]

let puyatLinesMorning: [String] = [
    "Puyat ka na naman, 'no?",
    "Good morning! Natulog ka ba?",
    "Umaga na pala. Kape ulit?",
    "Tumilaok na ang manok, gising ka pa rin?",
    "Almusal muna bago ang lahat.",
    "Magandang umaga sa mga walang tulog.",
]
