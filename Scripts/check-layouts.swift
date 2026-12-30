import Foundation
@main struct Probe {
    private static func sortedHint(_ layout: KeyboardLayout, _ character: Character) -> (code: Int, shift: Bool, option: Bool)? {
        if character == " " { return (49, false, false) }
        let value = String(character)
        for code in layout.glyphs.keys.sorted() {
            guard let glyph = layout.glyphs[code] else { continue }
            if glyph.base == value { return (code, false, false) }
            if glyph.shifted == value { return (code, true, false) }
        }
        for code in layout.glyphs.keys.sorted() {
            guard let glyph = layout.glyphs[code] else { continue }
            if glyph.option == value { return (code, false, true) }
            if glyph.optionShift == value { return (code, true, true) }
        }
        return nil
    }
    @MainActor static func main() throws {
        let layouts = LayoutCatalog.load()
        var cases = 0
        for language in PracticeLanguage.allCases {
            let matching = layouts.filter { $0.language == language.rawValue }
            print("\(language.rawValue): \(matching.count) layouts")
            precondition(!matching.isEmpty, "Missing language \(language)")
            for layout in matching {
                for shape in KeyboardShape.allCases {
                    var physical = layout
                    if shape == .ansi { physical.glyphs.removeValue(forKey: 10) }
                    var rng = SystemRandomNumberGenerator()
                    for input in NumericInput.allCases {
                        let lesson = NumericPractice.lesson(input: input, layout: physical, count: 12, using: &rng)
                        for digit in lesson {
                            let hint = NumericPractice.hint(for: digit, input: input, layout: physical)!
                            precondition(NumericPractice.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option, input: input, layout: physical) == digit)
                        }
                    }
                    let code = CodePractice.lesson(layout: physical, count: 12, using: &rng)
                    precondition(code.allSatisfy(physical.supported.contains))
                    for character in physical.supported.union(["🦄", " ", "\u{301}"]) {
                        let reference = sortedHint(physical, character)
                        let actual = physical.hint(for: character)
                        precondition(reference?.code == actual?.code && reference?.shift == actual?.shift && reference?.option == actual?.option, "Hint priority changed for \(layout.id): \(character)")
                    }
                    for character in physical.supported {
                        guard let hint = physical.hint(for: character) else { fatalError("Unreachable glyph \(layout.id): \(character)") }
                        precondition(physical.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option) == character)
                    }
                    for glyph in physical.glyphs.values {
                        for value in [glyph.base, glyph.shifted, glyph.option, glyph.optionShift] where value.count == 1 {
                            precondition(physical.supported.contains(value.first!), "Rejected reachable glyph \(layout.id): \(value)")
                        }
                    }
                }
                for level in 1...6 {
                    var preferences = Preferences(); preferences.language = language; preferences.capitals = true; preferences.numbers = true; preferences.punctuation = true
                    let text = LessonGenerator.generate(preferences: preferences, level: level, weaknesses: [:], supported: layout.supported)
                    precondition(!text.isEmpty, "Empty lesson \(layout.name)")
                    for character in text {
                        guard let hint = layout.hint(for: character) else { fatalError("Missing hint \(layout.name): \(character)") }
                        precondition(layout.character(code: hint.code, shift: hint.shift, caps: false, option: hint.option) == character)
                    }
                    cases += 1
                }
            }
        }
        print("Verified \(layouts.count) layouts, \(cases) generated lessons")
    }
}
