# MacKey 1.2.1 build 8 preview

Exact prior source d9e5be018fd92602f858fb60b4b88cc5419f9e57; hint optimization ac65dda4f5c653d915d85ba669214b19b359010a. No release or measured result yet.
Native checks compile actual MacKeyCore in both versions, changing only exact Keyboard.swift,
with native LayoutCatalog, all available layout/ANSI/ISO targets and artificial duplicate-key layers.
A/B compares byte-identical full hint tuples (including nil, code, Shift, Option and Unicode) and
checksum, 1 warmup + 7 alternating A/B pairs, same Swift 6 -O flags. Timed loop exercises repeated
synthetic lesson targets only, not actual keystrokes. CPU self/wall durations exclude report encoding;
RSS/peak footprint from macOS time -l include fixture/report; missing metrics null. Raw and
median/min/max in JSON. No real typing history/preferences or network. Existing separate synthetic
TextValidation/persistence measurements, full Swift tests, exact sorted-reference layout checks,
store checks, native Xcode project build, signed ARM64 archive and checksum all required.
Native preview captures actual light/dark application windows from temporary copies of the verified build with unique bundle IDs and empty synthetic MACKEY_DATA_DIR. Window IDs restricted to the fixture child PID, no AX, input, privacy grants or actual history. Capture report explicitly records unavailable hosted WindowServer captures; existing README screenshots stay until verified replacement PNGs are available.
If hint benchmark is not measurably better, report actual result rather than publish an unproven
speedup. Staging does not trigger CI; root may promote exact branch codex/key-hint-1.2.1.
