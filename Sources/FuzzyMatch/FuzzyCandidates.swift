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

/// A list of candidates prepared for scoring against one query after another.
///
/// While someone types, the same list is searched again for every key. In Smith-Waterman
/// mode most of that time goes on things that depend only on the candidates: lowercasing
/// them, and finding which characters and word boundaries each has. This keeps all of it,
/// so that each search only does the matching. In edit distance mode it is no faster than
/// scoring the strings.
///
/// ```swift
/// let matcher = FuzzyMatcher(config: .smithWaterman)
/// let candidates = matcher.prepare(candidates: fileNames)
/// var buffer = matcher.makeBuffer()
///
/// // For every key typed
/// let query = matcher.prepare(typed)
/// for index in candidates.texts.indices {
///     if let match = matcher.score(candidates, at: index, against: query, buffer: &buffer) {
///         print(candidates.texts[index], match.score)
///     }
/// }
/// ```
///
/// It takes some 100 bytes and 5 more for each byte of the text.
public struct FuzzyCandidates: Sendable {
    /// The candidates as they were given.
    public let texts: [String]

    /// All of them one after another, as ``FuzzyMatcher/lowercaseWithBonuses`` leaves them.
    @usableFromInline let storage: CandidateStorage

    /// One for each candidate, or none in edit distance mode.
    @usableFromInline let entries: [Entry]

    @usableFromInline
    struct Entry: Sendable {
        @usableFromInline let start: Int
        @usableFromInline let length: Int
        @usableFromInline let charBitmask: UInt64
        @usableFromInline let boundaryMask: UInt64
    }
}

extension FuzzyMatcher {
    /// Prepares a list that is going to be searched more than once.
    ///
    /// - Returns: Candidates for ``score(_:at:against:buffer:)`` of a matcher with the same
    ///   configuration as this one.
    public func prepare(candidates: some Sequence<String>) -> FuzzyCandidates {
        let texts = Array(candidates)
        guard case .smithWaterman(let swConfig) = config.algorithm else {
            return FuzzyCandidates(texts: texts, storage: CandidateStorage(maxLength: 0), entries: [])
        }
        var storage = CandidateStorage(maxLength: 0)
        storage.bytes.reserveCapacity(texts.reduce(0) { $0 + $1.utf8.count })
        storage.bonus.reserveCapacity(storage.bytes.capacity)
        var entries: [FuzzyCandidates.Entry] = []
        entries.reserveCapacity(texts.count)
        var scratch = CandidateStorage()
        for var text in texts {
            text.withUTF8 { utf8 in
                let (charBitmask, isASCII) = computeCharBitmaskWithASCIICheck(utf8)
                scratch.ensureCapacity(utf8.count)
                let length = lowercaseWithBonuses(utf8, isASCII: isASCII, swConfig: swConfig, into: &scratch)
                entries.append(
                    FuzzyCandidates.Entry(
                        start: storage.bytes.count,
                        length: length,
                        charBitmask: charBitmask,
                        boundaryMask: computeBoundaryMaskCompressed(originalBytes: utf8, isASCII: isASCII)
                    )
                )
                storage.bytes += scratch.bytes[..<length]
                storage.bonus += scratch.bonus[..<length]
            }
        }
        return FuzzyCandidates(texts: texts, storage: storage, entries: entries)
    }

    /// Scores one of a list of prepared candidates.
    ///
    /// - Returns: Just what ``score(_:against:buffer:)`` does for that candidate's text.
    @inlinable
    public func score(
        _ candidates: FuzzyCandidates,
        at index: Int,
        against query: FuzzyQuery,
        buffer: inout ScoringBuffer
    ) -> ScoredMatch? {
        guard !candidates.entries.isEmpty else {
            return score(candidates.texts[index], against: query, buffer: &buffer)
        }
        // Most candidates go no further than this, so nothing else is looked at before it.
        let candidate = candidates.entries[index]
        guard passesCharBitmask(
            queryMask: query.charBitmask,
            candidateMask: candidate.charBitmask,
            maxEditDistance: 0
        ), case .smithWaterman(let swConfig) = query.config.algorithm else { return nil }
        let queryLength = query.lowercased.count
        if queryLength == 0 {
            return ScoredMatch(score: 1.0, kind: .exact)
        }
        buffer.recordUsage(queryLength: queryLength, candidateLength: candidate.length)
        return buffer.withSmithWatermanBuffers { _, smithWatermanState, wordInitials in
            smithWatermanState.ensureCapacity(queryLength)
            return scoreLowercased(
                in: candidates.storage,
                from: candidate.start,
                length: candidate.length,
                boundaryMask: candidate.boundaryMask,
                against: query,
                swConfig: swConfig,
                smithWatermanState: &smithWatermanState,
                wordInitials: &wordInitials
            )
        }
    }
}
