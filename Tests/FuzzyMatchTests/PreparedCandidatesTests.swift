// ===----------------------------------------------------------------------===//
//
// This source file is part of the FuzzyMatch open source project
//
// Copyright (c) 2026 Ordo One, AB. and the FuzzyMatch project authors
// Licensed under Apache License v2.0
//
// See LICENSE for license information
//
// SPDX-License-Identifier: Apache-2.0
//
// ===----------------------------------------------------------------------===//

@testable import FuzzyMatch
import Testing

private let samples = [
    "", "a", "getUserById", "Crème brûlée – notes", "e\u{301}clair", "Über Straße", "ΣΟΦΟΣ", "Жук",
    "日本語 notes", "👩‍👩‍👧 family", "it’s “fine”", "foo_bar/baz.md", "2026-01-02 Weekly review",
    String(repeating: "ab ", count: 21) + "a", String(repeating: "note ", count: 30)
]
private let queries = ["", "a", "ab", "note", "gubi", "cb", "ut", "w r", "creme bru", "e", "σοφ", "жу", "語", "it's", "xyz"]

@Test(arguments: [MatchConfig.smithWaterman, MatchConfig()])
func preparedCandidatesScoreLikeStrings(config: MatchConfig) {
    let matcher = FuzzyMatcher(config: config)
    let candidates = matcher.prepare(candidates: samples)
    #expect(candidates.texts == samples)
    var buffer = matcher.makeBuffer()
    var stringBuffer = matcher.makeBuffer()
    for text in queries {
        let query = matcher.prepare(text)
        for index in samples.indices {
            let prepared = matcher.score(candidates, at: index, against: query, buffer: &buffer)
            let expected = matcher.score(samples[index], against: query, buffer: &stringBuffer)
            #expect(prepared == expected, "\(text) in \(samples[index])")
        }
    }
}

@Test func noPreparedCandidates() {
    #expect(FuzzyMatcher(config: .smithWaterman).prepare(candidates: []).texts.isEmpty)
}

// Bytes that match nothing make a candidate too long for the bitmasks, but don't change its score.
@Test func swShortAndLongCandidatesScoreTheSame() {
    var random = SplitMix(state: 7)
    var state = SmithWatermanState()
    var matches = 0
    for _ in 0..<20_000 {
        let candidate = (0..<Int.random(in: 1...64, using: &random)).map { _ in UInt8.random(in: 97...101, using: &random) }
        let bonus = candidate.map { _ in [0, 0, 5, 8, 9, 10].randomElement(using: &random)! as Int32 }
        let query = (0..<Int.random(in: 1...8, using: &random)).map { _ in UInt8.random(in: 97...101, using: &random) }
        let config = SmithWatermanConfig(
            penaltyGapStart: Int.random(in: 0...12, using: &random),
            penaltyGapExtend: Int.random(in: 0...4, using: &random)
        )
        func score(_ candidate: [UInt8], _ bonus: [Int32]) -> Int32 {
            smithWatermanScore(query: query, candidate: candidate, bonus: bonus, state: &state, config: config)
        }
        let short = score(candidate, bonus)
        #expect(short == score(candidate + [UInt8](repeating: 1, count: 64), bonus + [Int32](repeating: 0, count: 64)))
        if short > 0 { matches += 1 }
    }
    #expect(matches > 1_000)
}

@Test func bitmaskOfByte() {
    var random = SplitMix(state: 3)
    for count in 0...64 {
        let bytes = (0..<count).map { _ in [0, 1, 0x61, 0x7F, 0x80, 0xE1, 0xFF].randomElement(using: &random)! as UInt8 }
        for byte in [0, 1, 0x61, 0x7F, 0x80, 0xE1, 0xFF] as [UInt8] {
            let expected = bytes.indices.reduce(UInt64(0)) { bytes[$1] == byte ? $0 | (1 << $1) : $0 }
            #expect(bytes.withUnsafeBufferPointer { bitmask(of: byte, in: $0) } == expected)
        }
    }
}

/// So that a failure happens again.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
