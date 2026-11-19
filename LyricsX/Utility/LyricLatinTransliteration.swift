import Foundation

enum LyricLatinTransliteration {
    enum Script {
        case korean
        case cyrillic
    }

    struct Span {
        let script: Script
        let range: NSRange

        func annotation(in text: NSString, korean: Bool, cyrillic: Bool) -> (String, NSRange)? {
            let raw = text.substring(with: range)
            switch script {
            case .korean:
                guard korean, let result = KoreanLyricRomanization.romanize(raw) else { return nil }
                return (result, range)
            case .cyrillic:
                guard cyrillic,
                      let latin = raw.precomposedStringWithCanonicalMapping
                          .applyingTransform(.init(rawValue: "Cyrillic-Latin"), reverse: false)?
                          .precomposedStringWithCanonicalMapping,
                      latin.range(of: #"\p{sc=Latin}"#, options: .regularExpression) != nil,
                      latin.range(of: #"\p{sc=Cyrillic}"#, options: .regularExpression) == nil else { return nil }
                return (latin, range)
            }
        }
    }

    // The first scalar anchors the script; combining marks stay attached to
    // their own word. Match against the original string for Core Text offsets.
    private static let scriptRuns = try! NSRegularExpression(
        pattern: #"(\p{sc=Hangul}[\p{sc=Hangul}\p{M}]*)|(\p{sc=Cyrillic}[\p{sc=Cyrillic}\p{M}]*)"#
    )

    static func spans(in text: String) -> [Span] {
        scriptRuns.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            Span(script: $0.range(at: 1).location == NSNotFound ? .cyrillic : .korean, range: $0.range)
        }
    }
}

/// Word-level Revised Romanization for modern Hangul. Applies common
/// pronunciation changes within the word; it does not infer morphology or
/// pronunciation across word boundaries.
enum KoreanLyricRomanization {
    private enum Onset: Int {
        case g, kk, n, d, tt, r, m, b, pp, s, ss, silent, j, jj, ch, k, t, p, h

        var latin: String { Self.spelling[rawValue] }

        private static let spelling = [
            "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "",
            "j", "jj", "ch", "k", "t", "p", "h",
        ]
    }

    private enum Coda: Int {
        case none, g, kk, gs, n, nj, nh, d, r, rg, rm, rb, rs, rt, rp, rh
        case m, b, bs, s, ss, ng, j, ch, k, t, p, h

        var parts: (base: Self, edge: Self) {
            switch self {
            case .gs: return (.g, .s)
            case .nj: return (.n, .j)
            case .nh: return (.n, .h)
            case .rg: return (.r, .g)
            case .rm: return (.r, .m)
            case .rb: return (.r, .b)
            case .rs: return (.r, .s)
            case .rt: return (.r, .t)
            case .rp: return (.r, .p)
            case .rh: return (.r, .h)
            case .bs: return (.b, .s)
            default: return (.none, self)
            }
        }

        func terminal(before next: Onset?) -> Self {
            switch self {
            case .rg where next == .g: return .r
            case .kk, .gs, .rg, .k: return .g
            case .nj, .nh: return .n
            case .rb, .rs, .rt, .rh: return .r
            case .rm: return .m
            case .rp, .bs, .p: return .b
            case .s, .ss, .j, .ch, .t, .h: return .d
            default: return self
            }
        }

        var latin: String {
            switch terminal(before: nil) {
            case .g: return "k"
            case .n: return "n"
            case .d: return "t"
            case .r: return "l"
            case .m: return "m"
            case .b: return "p"
            case .ng: return "ng"
            default: return ""
            }
        }

        func linkedOnset(before vowel: Int) -> Onset? {
            if vowel == KoreanLyricRomanization.iVowel {
                if self == .d { return .j }
                if self == .t { return .ch }
            }
            switch self {
            case .g: return .g
            case .kk: return .kk
            case .n: return .n
            case .d: return .d
            case .r: return .r
            case .m: return .m
            case .b: return .b
            case .s: return .s
            case .ss: return .ss
            case .j: return .j
            case .ch: return .ch
            case .k: return .k
            case .t: return .t
            case .p: return .p
            default: return nil
            }
        }
    }

    private struct Syllable {
        var onset: Onset
        let vowel: Int
        var coda: Coda

        init?(_ scalar: Unicode.Scalar) {
            guard (0xAC00 ... 0xD7A3).contains(scalar.value) else { return nil }
            let index = Int(scalar.value - 0xAC00)
            guard let onset = Onset(rawValue: index / (21 * 28)),
                  let coda = Coda(rawValue: index % 28) else { return nil }
            self.onset = onset
            self.vowel = (index / 28) % 21
            self.coda = coda
        }
    }

    private static let vowels = [
        "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe",
        "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i",
    ]
    private static let iVowel = 20

    static func romanize(_ word: String) -> String? {
        let scalars = word.precomposedStringWithCanonicalMapping.unicodeScalars
        var syllables = scalars.compactMap(Syllable.init)
        guard !syllables.isEmpty, syllables.count == scalars.count else { return nil }

        for index in syllables.indices.dropFirst() {
            var left = syllables[index - 1]
            var right = syllables[index]
            applyBoundary(left: &left, right: &right)
            syllables[index - 1] = left
            syllables[index] = right
        }

        var result = ""
        for (index, syllable) in syllables.enumerated() {
            let lateral = syllable.onset == .r && index > 0 && syllables[index - 1].coda == .r
            result += (lateral ? "l" : syllable.onset.latin) + vowels[syllable.vowel] + syllable.coda.latin
        }
        return result
    }

    private static func applyBoundary(left: inout Syllable, right: inout Syllable) {
        guard left.coda != .none else { return }
        let (base, edge) = left.coda.parts

        // Liaison retains the original final consonant, before neutralization.
        // With a vowel after ㅎ, that consonant drops and the other final can link.
        if right.onset == .silent {
            if edge == .h {
                left.coda = .none
                right.onset = base.linkedOnset(before: right.vowel) ?? .silent
            } else if let linked = edge.linkedOnset(before: right.vowel) {
                left.coda = base
                right.onset = linked
            }
            return
        }

        if edge == .h {
            let aspirated: Onset?
            switch right.onset {
            case .g: aspirated = .k
            case .d: aspirated = .t
            case .j: aspirated = .ch
            case .s: aspirated = .s // Revised Romanization omits automatic tensing.
            default: aspirated = nil
            }
            if let aspirated {
                left.coda = base
                right.onset = aspirated
                return
            }
        } else if right.onset == .h {
            let aspirated: Onset?
            switch edge.terminal(before: .h) {
            case .g: aspirated = .k
            case .d: aspirated = edge == .j || ((edge == .d || edge == .t) && right.vowel == iVowel) ? .ch : .t
            case .b: aspirated = .p
            default: aspirated = nil
            }
            if let aspirated {
                left.coda = base
                right.onset = aspirated
                return
            }
        }

        left.coda = left.coda.terminal(before: right.onset)
        if (left.coda == .r && right.onset == .n) || (left.coda == .n && right.onset == .r) {
            left.coda = .r
            right.onset = .r
        } else if right.onset == .r && left.coda != .r {
            right.onset = .n
        }

        if right.onset == .n || right.onset == .m {
            switch left.coda {
            case .g: left.coda = .ng
            case .d: left.coda = .n
            case .b: left.coda = .m
            default: break
            }
        }
    }
}
