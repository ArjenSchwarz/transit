extension Sequence {
    /// Transforms elements in order, skips the ones the transform rejects (returns nil for),
    /// and stops once `maxCount` results are collected.
    ///
    /// Unlike `prefix(maxCount)` followed by `compactMap`, rejected elements do not use up
    /// result slots (T-2081).
    nonisolated func compactMapPrefix<Result>(
        _ maxCount: Int,
        _ transform: (Element) -> Result?
    ) -> [Result] {
        var results: [Result] = []
        for element in self {
            guard results.count < maxCount else { break }
            if let result = transform(element) {
                results.append(result)
            }
        }
        return results
    }
}
