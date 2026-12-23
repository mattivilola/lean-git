import SwiftUI
import GitCore

extension MergeProgress.Step {
    var title: String {
        switch self {
        case .compare: "Comparing branches"
        case .fetch: "Fetching destination"
        case .preview: "Checking for conflicts"
        case .confirmPreview: "Verifying remote tip"
        case .recheck: "Rechecking remote and local branches"
        case .sparseCheckout: "Preparing isolated Git index"
        case .checkout: "Preparing temporary checkout"
        case .merge: "Creating merge commit"
        case .validate: "Verifying local merge"
        case .checkRemote: "Checking remote before push"
        case .push: "Pushing merge commit"
        case .verifyRemote: "Verifying remote commit"
        case .cleanup: "Push verified · Removing temporary checkout"
        }
    }

    var detail: String {
        switch self {
        case .sparseCheckout: "Git is preparing the merge without copying the full project. Your files stay in place."
        case .checkout: "Git is checking out the destination’s files separately so your working files stay in place."
        case .merge: "Git is merging the reviewed commits and running configured hooks."
        case .validate: "Checking the parents, file tree and working files against the preview."
        case .push: "Waiting for Git and the remote server. Keep Lean Git open."
        case .verifyRemote: "Checking which commit the server has. Avoid pushing again."
        case .cleanup: "The server has the merge commit. Only local cleanup remains."
        default: "Keep Lean Git open while Git finishes this step."
        }
    }
}

private func clockText(_ value: Duration) -> String {
    let seconds = max(0,value.components.seconds)
    return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
}

extension MergeProgress {
    var failureContext: String {
        let status = snapshot()
        return status.step.title+" (after "+clockText(status.elapsed)+")"
    }
}

/// Only this small view ticks. The repository and history are never refreshed by the timer.
struct MergeStatus: View {
    let progress: MergeProgress
    let completed: Bool
    @State private var details = false

    var body: some View {
        MergeClock(progress:progress,completed:completed) { status in
            HStack(spacing:8) {
                if !completed {
                    ProgressView().controlSize(.small)
                    Text("\(status.number) of \(status.total)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    Text(status.step.title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength:0)
                }
                Button {
                    details.toggle()
                } label: {
                    HStack(spacing:4) {
                        Image(systemName:"clock")
                        Text(clockText(status.elapsed)).monospacedDigit()
                        Image(systemName:"chevron.down").font(.caption2)
                    }.fixedSize()
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Merge timings, "+clockText(status.elapsed)+" elapsed")
                .popover(isPresented:$details,arrowEdge:.bottom) {
                    MergeDetails(progress:progress,completed:completed)
                }
            }
            .help(completed ? "Show timings for "+progress.destination :
                    status.step.title+" · "+progress.destination+" · Click the clock for details")
        }
    }
}

private struct MergeDetails: View {
    let progress: MergeProgress
    let completed: Bool
    var body: some View {
        MergeClock(progress:progress,completed:completed) { status in
            VStack(alignment:.leading,spacing:10) {
                Text(progress.destination).font(.headline).lineLimit(1).truncationMode(.middle)
                ForEach(status.timings.indices,id:\.self) { i in
                    let row = status.timings[i]
                    let current = !status.finished && i == status.timings.count - 1
                    HStack {
                        Image(systemName:current ? "clock" : "checkmark.circle.fill")
                            .foregroundStyle(current ? LeanBrand.accent : .green)
                        Text(row.step == .cleanup && status.finished ? "Removed temporary checkout" : row.step.title)
                        Spacer()
                        Text(row.duration < .seconds(1) ? "<1s" : clockText(row.duration)).monospacedDigit()
                    }
                }
                Divider()
                if status.finished {
                    HStack { Text("Total"); Spacer(); Text(clockText(status.elapsed)).monospacedDigit() }.bold()
                } else {
                    Text(status.step.detail).foregroundStyle(.secondary).fixedSize(horizontal:false, vertical:true)
                }
            }.padding(16).frame(width:370)
        }
    }
}

private struct MergeClock<Content: View>: View {
    let progress: MergeProgress
    let completed: Bool
    @ViewBuilder let content: (MergeProgress.Snapshot) -> Content
    var body: some View {
        if completed { content(progress.snapshot()) }
        else { TimelineView(.periodic(from:.now, by:1)) { _ in content(progress.snapshot()) } }
    }
}
