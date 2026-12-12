//
//  LyricsCache.swift
//  UnchartedOS
//
//  Concurrency-safe bounded in-memory cache and in-flight request deduplicator.
//

import Foundation

/// Thread-safe actor for caching resolved lyrics and deduplicating network requests.
actor LyricsCache {
    private let capacity: Int
    private var cache: [LyricsLookupKey: LyricsResult] = [:]
    private var insertionOrder: [LyricsLookupKey] = []
    private var inFlightTasks: [LyricsLookupKey: (id: UUID, task: Task<LyricsResult, Error>)] = [:]

    init(capacity: Int = 100) {
        self.capacity = max(0, capacity)
    }

    /// Retrieve cached lyrics for a given lookup key.
    func get(for key: LyricsLookupKey) -> LyricsResult? {
        cache[key]
    }

    /// Store a resolved lyrics result in the cache with bounded insertion-order eviction.
    func set(_ result: LyricsResult, for key: LyricsLookupKey) {
        guard capacity > 0 else { return }
        if cache[key] == nil {
            insertionOrder.append(key)
            if insertionOrder.count > capacity {
                let oldestKey = insertionOrder.removeFirst()
                cache.removeValue(forKey: oldestKey)
            }
        }
        cache[key] = result
    }

    /// Share one lookup among callers requesting the same key.
    func resolve(
        for key: LyricsLookupKey,
        fetch: @escaping @Sendable () async throws -> LyricsResult
    ) async throws -> LyricsResult {
        try Task.checkCancellation()
        if let cached = get(for: key) { return cached }
        if let existing = inFlightTasks[key] {
            let result = try await existing.task.value
            try Task.checkCancellation()
            return result
        }

        let id = UUID()
        let task = Task { try await fetch() }
        inFlightTasks[key] = (id, task)
        let outcome = await task.result

        if inFlightTasks[key]?.id == id {
            inFlightTasks[key] = nil
            if case let .success(result) = outcome { set(result, for: key) }
        }
        try Task.checkCancellation()
        return try outcome.get()
    }

    /// Clear all cached entries and tasks.
    func clear() {
        cache.removeAll()
        insertionOrder.removeAll()
        for lookup in inFlightTasks.values { lookup.task.cancel() }
        inFlightTasks.removeAll()
    }
}
