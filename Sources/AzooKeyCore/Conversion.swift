import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public struct InputLine: Decodable {
    let input: String
    let context: String?
    let zenzai: ZenzaiConfig?

    struct ZenzaiConfig: Decodable {
        let weight: String
        let inferenceLimit: Int?
        let requestRichCandidates: Bool?
        let version: Int?
        let maxLeftSideContextLength: Int?
        let profile: String?
        let topic: String?
        let style: String?
        let preference: String?
    }
}

struct OutputCandidate: Encodable {
    let text: String
    let score: Double
    let segments: [OutputSegment]
}

struct OutputSegment: Encodable {
    let text: String
    let inputRange: OutputRange
}

struct OutputRange: Encodable {
    let start: Int
    let end: Int
}

public struct OutputLine: Encodable {
    let candidates: [OutputCandidate]

    public static func empty() -> OutputLine {
        OutputLine(candidates: [])
    }
}

private func containsKanji(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        switch scalar.value {
        case 0x3400...0x4DBF, // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0xF900...0xFAFF, // CJK Compatibility Ideographs
             0x20000...0x2A6DF, // CJK Unified Ideographs Extension B
             0x2A700...0x2B73F, // Extension C
             0x2B740...0x2B81F, // Extension D
             0x2B820...0x2CEAF, // Extension E/F
             0x2CEB0...0x2EBEF: // Extension G
            return true
        default:
            continue
        }
    }
    return false
}

private func isAllHiragana(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    for scalar in text.unicodeScalars {
        // In IME usage, all-hiragana candidates near the top feel unnatural,
        // so only the Hiragana block is treated as hiragana here.
        let v = scalar.value
        if (0x3040...0x309F).contains(v) { continue } // Hiragana
        if v == 0x30FC { continue } // Prolonged sound mark
        return false
    }
    return true
}

private func isAllKatakana(_ text: String) -> Bool {
    guard !text.isEmpty else { return false }
    for scalar in text.unicodeScalars {
        // In IME usage, all-katakana candidates near the top feel unnatural,
        // so only the Katakana blocks are treated as katakana here.
        let v = scalar.value
        if (0x30A0...0x30FF).contains(v) { continue } // Katakana
        if (0x31F0...0x31FF).contains(v) { continue } // Katakana Phonetic Extensions
        if (0xFF65...0xFF9F).contains(v) { continue } // Halfwidth Katakana
        if v == 0x30FC { continue } // Prolonged sound mark
        return false
    }
    return true
}

private func documentDirectoryURL() -> URL {
    let fileManager = FileManager.default
    if let url = try? fileManager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
        return url
    }
    let fallback = fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
    try? fileManager.createDirectory(at: fallback, withIntermediateDirectories: true)
    return fallback
}

private func isClauseBoundary(formerRcid: Int, latterLcid: Int) -> Bool {
    // Reconstruct clause boundaries on the best path using wordTypes from AzooKeyKanaKanjiConverter.
    // IME-style clause boundaries are used for cursor movement and re-conversion UX.
    let latterType = DicdataStore.wordTypes[latterLcid]
    if latterType == 3 { return false } // BOS/EOS
    let formerType = DicdataStore.wordTypes[formerRcid]
    if formerType == 3 { return false } // BOS/EOS
    if latterType == 0 { return formerType != 0 } // Prefix
    if latterType == 1 { return formerType != 0 } // Content
    return false
}

private func segmentsFromBestPath(candidate: Candidate) -> [OutputSegment] {
    // Candidate.data is the node sequence (DicdataElement) on the best path for that candidate.
    // Extract clause boundaries and input ranges to build segments.
    var segments: [OutputSegment] = []
    segments.reserveCapacity(8)

    var currentText = ""
    var segmentStart = 0
    var inputIndex = 0
    var prevRcid = CIDData.BOS.cid

    func flushIfNeeded(end: Int) {
        guard !currentText.isEmpty else { return }
        segments.append(
            OutputSegment(
                text: currentText,
                inputRange: OutputRange(start: segmentStart, end: end)
            )
        )
        currentText = ""
        segmentStart = end
    }

    for element in candidate.data {
        guard !element.word.isEmpty else { continue }

        if !currentText.isEmpty, isClauseBoundary(formerRcid: prevRcid, latterLcid: element.lcid) {
            flushIfNeeded(end: inputIndex)
        } else if currentText.isEmpty {
            segmentStart = inputIndex
        }

        currentText.append(element.word)
        inputIndex += element.ruby.count
        prevRcid = element.rcid
    }
    flushIfNeeded(end: inputIndex)

    // Safety: avoid emitting broken segments if expectations diverge (UI cursor movement would break).
    if segments.map(\.text).joined() != candidate.text || inputIndex != candidate.correspondingCount {
        return [
            OutputSegment(
                text: candidate.text,
                inputRange: OutputRange(start: 0, end: candidate.correspondingCount)
            )
        ]
    }
    return segments
}

@discardableResult
private func ensureDirectory(_ url: URL) -> URL {
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
public final class AzooKeyConverter {
    private let baseOptions: ConvertRequestOptions
    private let dicdataStore: DicdataStore
    private let converter: KanaKanjiConverter

    public init() {
        // Share initialization with the CLI and load dictionaries/Zenzai only once.
        let baseDir = ensureDirectory(documentDirectoryURL().appendingPathComponent("azookey-tools", isDirectory: true))
        let memoryDir = ensureDirectory(baseDir.appendingPathComponent("memory", isDirectory: true))
        let sharedDir = ensureDirectory(baseDir.appendingPathComponent("shared", isDirectory: true))

        baseOptions = ConvertRequestOptions.withDefaultDictionary(
            N_best: 100,
            requireJapanesePrediction: true,
            requireEnglishPrediction: false,
            keyboardLanguage: .ja_JP,
            learningType: .nothing,
            maxMemoryCount: 0,
            shouldResetMemory: false,
            memoryDirectoryURL: memoryDir,
            sharedContainerURL: sharedDir,
            zenzaiMode: .off,
            metadata: nil
        )

        dicdataStore = DicdataStore(convertRequestOptions: baseOptions)
        converter = KanaKanjiConverter(dicdataStore: dicdataStore)
    }

    public func convert(_ inputLine: InputLine) -> OutputLine {
        var composingText = ComposingText()
        composingText.insertAtCursorPosition(inputLine.input, inputStyle: .direct)

        let totalInputLength = composingText.input.count

        let zenzaiMode: ConvertRequestOptions.ZenzaiMode = {
            guard let zenzai = inputLine.zenzai else {
                return .off
            }
            let weightPath = zenzai.weight.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !weightPath.isEmpty else {
                return .off
            }
            let weightURL = URL(fileURLWithPath: weightPath)
            guard FileManager.default.fileExists(atPath: weightURL.path) else {
                return .off
            }

            let rawLeftSideContext = inputLine.context ?? ""
            let leftSideContext: String = if let maxLen = zenzai.maxLeftSideContextLength {
                String(rawLeftSideContext.suffix(maxLen))
            } else {
                rawLeftSideContext
            }
            let versionDependentMode: ConvertRequestOptions.ZenzaiVersionDependentMode = switch zenzai.version ?? 3 {
            case 2:
                .v2(.init(profile: zenzai.profile, leftSideContext: leftSideContext))
            case 1:
                .v1
            default:
                .v3(.init(profile: zenzai.profile, topic: zenzai.topic, style: zenzai.style, preference: zenzai.preference, leftSideContext: leftSideContext))
            }

            return .on(
                weight: weightURL,
                inferenceLimit: zenzai.inferenceLimit ?? 10,
                requestRichCandidates: zenzai.requestRichCandidates ?? false,
                personalizationMode: nil,
                versionDependentMode: versionDependentMode
            )
        }()

        var options = baseOptions
        options.zenzaiMode = zenzaiMode

        // Keep Zenzai behavior intact and apply only post-processing (filter + ranking) for IME UX.
        //
        // 1) Drop partial candidates: ones that do not consume the full input are confusing in IME UI.
        // 2) Penalize kana-only candidates: avoid all-hiragana/katakana ranking too high.
        // 3) Apply Zenzai score only to candidates containing kanji and normalize by length.

        let onResult = converter.requestCandidates(composingText, options: options)
        let onCandidates = onResult.mainResults.filter { $0.correspondingCount >= totalInputLength }

        var offOptions = options
        offOptions.zenzaiMode = .off
        let offResult = converter.requestCandidates(composingText, options: offOptions)
        let offCandidates = offResult.mainResults.filter { $0.correspondingCount >= totalInputLength }

        // Use the max dict score when multiple candidates share the same text.
        var bestDictScoreByText: [String: Double] = [:]
        bestDictScoreByText.reserveCapacity(offCandidates.count)
        for cand in offCandidates {
            let score = Double(cand.value)
            if let existing = bestDictScoreByText[cand.text] {
                if score > existing { bestDictScoreByText[cand.text] = score }
            } else {
                bestDictScoreByText[cand.text] = score
            }
        }

        struct ScoredCandidate {
            let candidate: Candidate
            let dictScore: Double
            let finalScore: Double
            let containsKanji: Bool
            let segments: [OutputSegment]
        }

        var scored: [ScoredCandidate] = []
        scored.reserveCapacity(onCandidates.count)
        for cand in onCandidates {
            let text = cand.text
            let contains = containsKanji(text)

            let onScore = Double(cand.value)
            let dictScore = bestDictScoreByText[text] ?? onScore
            let rawZenzaiScore = onScore - dictScore
            let normalizedZenzaiScore = rawZenzaiScore / Double(max(1, text.count))

            // Only add Zenzai score to kanji-containing candidates to avoid kana-only top ranks.
            let zenzaiContribution = contains ? normalizedZenzaiScore : 0

            // Script-style penalties (example values).
            let katakanaPenalty = (!contains && isAllKatakana(text)) ? 50.0 : 0.0
            let hiraganaPenalty = (!contains && isAllHiragana(text)) ? 30.0 : 0.0

            let finalScore = dictScore + zenzaiContribution - katakanaPenalty - hiraganaPenalty
            scored.append(.init(candidate: cand, dictScore: dictScore, finalScore: finalScore, containsKanji: contains, segments: segmentsFromBestPath(candidate: cand)))
        }

        scored.sort {
            if $0.finalScore != $1.finalScore { return $0.finalScore > $1.finalScore }
            if $0.containsKanji != $1.containsKanji { return $0.containsKanji && !$1.containsKanji }
            return $0.dictScore > $1.dictScore
        }

        // Ensure a kanji-containing full sentence is ranked first when present.
        if let first = scored.first, !first.containsKanji, let idx = scored.firstIndex(where: { $0.containsKanji }) {
            let item = scored.remove(at: idx)
            scored.insert(item, at: 0)
        }

        // Deduplicate (show each text at most once).
        var seen = Set<String>()
        seen.reserveCapacity(scored.count)
        let finalCandidates: [OutputCandidate] = scored
            .filter { seen.insert($0.candidate.text).inserted }
            .prefix(100)
            .map { OutputCandidate(text: $0.candidate.text, score: $0.finalScore, segments: $0.segments) }

        return OutputLine(candidates: finalCandidates)
    }
}
