/// Spaces background refreshes by what the last one cost, so a slow checkout or a busy writer cannot keep Git running.
public struct RefreshPace: Sendable {
    private var ended: ContinuousClock.Instant?
    private var duration = Duration.zero
    public init() {}
    public mutating func finished(from start:ContinuousClock.Instant, to end:ContinuousClock.Instant) {
        duration = end - start
        ended = end
    }
    /// How much longer to wait before the next refresh.
    public func wait(at now:ContinuousClock.Instant, active:Bool) -> Duration {
        guard let ended else { return .zero }
        let gap = active ? max(.milliseconds(250),duration * 4) : max(.seconds(2),duration * 10)
        return max(.zero,gap - (now - ended))
    }
}
