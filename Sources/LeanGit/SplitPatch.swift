import SwiftUI
import GitCore

struct SplitPatch: View {
    let tab: Session
    @State private var rows:[SplitLine] = []
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                Text("Before").frame(maxWidth:.infinity)
                Text("After").frame(maxWidth:.infinity)
            }.font(.caption.bold()).foregroundStyle(.secondary).padding(.vertical,5)
            Divider()
            if rows.isEmpty { Spacer(); ProgressView(); Spacer() }
            else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(rows.indices,id:\.self) { i in
                            let row = rows[i]
                            if row.changed || row.right != nil {
                                HStack(alignment:.top,spacing:1) {
                                    cell(row.left,row.changed ? .red : .clear)
                                    cell(row.right,row.changed ? .green : .clear)
                                }
                            } else { cell(row.left,LeanBrand.accent) }
                        }
                    }
                }
            }
        }.task(id:tab.patch.lines) {
            let lines = tab.patch.lines
            let result = await Task.detached(priority:.userInitiated) { SplitLine.align(lines) }.value
            if !Task.isCancelled { rows = result }
        }
    }
    func cell(_ text:String?,_ color:Color) -> some View {
        Text(verbatim:text ?? " ").font(.system(size:12,design:.monospaced))
            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            .padding(.vertical,3).padding(.horizontal,6)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(text == nil ? Color.secondary.opacity(0.06) : color.opacity(0.12))
    }
}
