import SwiftUI
import GitCore

struct IncomingList: View {
    let tab: Session
    let review: Comparison

    var body: some View {
        if review.incoming.isEmpty {
            ContentUnavailableView("Already integrated",systemImage:"checkmark.circle",
                description:Text(review.target.short+" contains every commit from "+review.source.short+"."))
        } else {
            List(selection:Binding<String?>(get:{ tab.selection?.id },set:{ id in
                guard let item = review.incoming.first(where:{ $0.id == id }) else { return }
                tab.select(item,inComparison:true)
            })) {
                ForEach(review.incoming) { commit in
                    VStack(alignment:.leading, spacing:5) {
                        Text(commit.subject).fontWeight(.medium).lineLimit(2)
                        HStack {
                            Text(commit.id.prefix(8)).monospaced()
                            Text(commit.author).lineLimit(1)
                            Spacer()
                            Text(commit.date,format:.dateTime.month().day().hour().minute())
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical,5).tag(commit.id)
                        .contextMenu {
                            Button("Show changes") { tab.select(commit,inComparison:true) }
                            Button("Copy commit hash") { copyText(commit.id) }
                            Button("Copy commit title") { copyText(commit.subject) }
                            if let owner = tab.currentBranch, commit.parents.count <= 1 {
                                Button("Cherry-pick on "+owner.short+"…") { tab.previewHistory(.pick,commit:commit.id) }
                                    .disabled(tab.stale || tab.busy != nil)
                            }
                        }
                }
            }.listStyle(.inset)
        }
    }
}
