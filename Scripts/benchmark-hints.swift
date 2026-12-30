import Darwin
import Foundation

/// Runs the real KeyboardLayout.hint in both exact source versions. No user
/// typing history, input events, saved preferences, or network.
@main struct HintBenchmark {
    static func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec)
            + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
    struct Case {
        let layout: KeyboardLayout
        let shape: String
        let text: [Character]
    }
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("result file required") }
        let result = URL(fileURLWithPath: CommandLine.arguments[1])
        // Native hosted system input-source layouts plus built-in fallbacks.
        // Sorting IDs and characters makes output independent of hash order.
        let layouts = LayoutCatalog.load().sorted { $0.id < $1.id }
        let extra = KeyboardLayout(id: "fixture.duplicate.layers", name: "Fixture",
             language: "en", glyphs: [
                20: KeyGlyph("a", "B", option: "z", optionShift: "A"),
                10: KeyGlyph("a", "a", option: "z", optionShift: "A"),
                30: KeyGlyph("Z", "B", option: "q", optionShift: "Q"),
                2: KeyGlyph("x", "z", option: "B", optionShift: "a")
             ])
        var cases: [Case] = []
        for layout in layouts + [extra] {
            for shape in KeyboardShape.allCases {
                var physical = layout
                if shape == .ansi { physical.glyphs.removeValue(forKey: 10) }
                let chars = physical.supported.union([" ", "🦄", "\u{301}", "é", "ё"]).sorted { String($0) < String($1) }
                cases.append(Case(layout: physical, shape: shape.rawValue, text: chars))
            }
        }
        precondition(!cases.isEmpty)
        // Exact tuple report once, including missing targets. Stored outside
        // the timed loop to avoid timing JSON serialization instead of lookup.
        var evidence: [[String: Any]] = []
        for c in cases {
            for character in c.text {
                let hint = c.layout.hint(for: character)
                let code: Any = hint.map { $0.code as Any } ?? NSNull()
                let shifted: Any = hint.map { $0.shift as Any } ?? NSNull()
                let option: Any = hint.map { $0.option as Any } ?? NSNull()
                evidence.append(["id":c.layout.id,"shape":c.shape,"character":String(character),
                                 "code":code,"shift":shifted,"option":option])
            }
        }
        let start = DispatchTime.now().uptimeNanoseconds, u0 = cpu()
        var checksum: Int64 = 0, lookups = 0
        // Repeated synthetic lesson-target queries, not actual user keystrokes.
        for _ in 0..<160 {
            for c in cases {
                for character in c.text {
                    if let hint = c.layout.hint(for: character) {
                        checksum += Int64(hint.code * 4 + (hint.shift ? 2 : 0) + (hint.option ? 1 : 0))
                    } else { checksum += 997 }
                    lookups += 1
                }
            }
        }
        let end = DispatchTime.now().uptimeNanoseconds, u1 = cpu()
        let bytes = try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys])
        try bytes.write(to: result)
        let report: [String:Any] = ["wall_s":Double(end-start)/1e9, "cpu_s":u1-u0,
            "cases":evidence.count,"layouts":layouts.count,"shapes":cases.count,"lookups":lookups,"checksum":checksum]
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) + Data([10]))
    }
}
