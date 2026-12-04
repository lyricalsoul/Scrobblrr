//
//  RegexCache.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/1/26.
//

import Foundation

nonisolated final class RegexCache: @unchecked Sendable {
    static let shared = RegexCache()

    private let lock = NSLock()
    private var cache: [String: Regex<AnyRegexOutput>?] = [:]
    private var compiled = 0

    static let limit = 256

    var compileCount: Int {
        lock.withLock { compiled }
    }

    var count: Int {
        lock.withLock { cache.count }
    }

    func regex(for pattern: String) -> Regex<AnyRegexOutput>? {
        lock.withLock {
            if let cached = cache[pattern] { return cached }
            compiled += 1
            // ponytail: the editor compiles every keystroke, so the cache just resets when full
            if cache.count >= Self.limit { cache.removeAll() }
            let regex = try? Regex(pattern).ignoresCase()
            cache[pattern] = .some(regex)
            return regex
        }
    }
}
