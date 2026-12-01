// Entry point of the stand-alone test executable (see test.sh). Logic lives in src/SelfTest.swift.
import Foundation

let core = runCoreSelfTests()
let icons = runIconSelfTests()      // src/Icons.swift: draws into bitmaps, no window needed
exit(core == 0 && icons == 0 ? 0 : 1)
