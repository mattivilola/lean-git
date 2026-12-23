import Foundation
import Synchronization

/// One operation, independent of the on-disk recovery journal. No timers or extra Git commands.
public final class MergeProgress: Sendable {
    public enum Step: Sendable, Equatable {
        case compare, fetch, preview, confirmPreview
        case recheck, checkout, sparseCheckout, merge, validate, checkRemote, push, verifyRemote, cleanup
    }
    public struct Snapshot: Sendable {
        public let step: Step
        public let number, total: Int
        public let elapsed, stepElapsed: Duration
        public let timings: [(step:Step, duration:Duration)]
        public let finished: Bool
    }
    private struct History {
        var starts: [(step:Step, time:ContinuousClock.Instant)] = []
        var end: ContinuousClock.Instant?
    }
    private let history = Mutex(History())
    public let destination: String
    private let steps: [Step]

    public init(previewing destination: String) {
        self.destination = destination
        steps = [.compare, .fetch, .preview, .confirmPreview]
    }
    public init(_ plan: MergePlan, retry: Bool = false) {
        destination = plan.publication
        var path: [Step] = []
        if !retry {
            path.append(.recheck)
            if !plan.updatesCurrent { path.append(.checkout) }
            path += [.merge, .validate]
        }
        path += [.checkRemote, .push, .verifyRemote]
        if !plan.updatesCurrent { path.append(.cleanup) }
        steps = path
    }

    func begin(_ step: Step, at now: ContinuousClock.Instant = .now) {
        history.withLock {
            guard $0.end == nil, $0.starts.last?.step != step else { return }
            $0.starts.append((step, now))
        }
    }

    public func finish(at now: ContinuousClock.Instant = .now) {
        history.withLock { if $0.end == nil { $0.end = now } }
    }

    public func snapshot() -> Snapshot {
        let state = history.withLock { $0 }
        let now = state.end ?? .now
        let current = state.starts.last?.step ?? steps[0]
        let index = steps.firstIndex(of:current == .sparseCheckout ? .checkout : current) ?? 0
        let timings = zip(state.starts, state.starts.dropFirst().map(\.time) + [now]).map {
            (step:$0.0.step, duration:$0.0.time.duration(to:$0.1))
        }
        return Snapshot(step:current, number:index + 1, total:steps.count,
                        elapsed:(state.starts.first?.time ?? now).duration(to:now),
                        stepElapsed:timings.last?.duration ?? .zero,
                        timings:timings, finished:state.end != nil)
    }
}
