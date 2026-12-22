import SwiftUI
import GitCore

/// Both columns share one vertical scroll position and one row height per pair.
struct ConflictSides: View {
    let block:ConflictBlock
    let leftTitle,rightTitle:String
    @State private var rows:[ConflictLine]?
    @State private var large = false
    private struct Key:Hashable {
        let left,right:String
        func hash(into hasher:inout Hasher) { hasher.combine(left); hasher.combine(right) }
        static func ==(a:Self,b:Self) -> Bool {
            a.left.utf8.elementsEqual(b.left.utf8) && a.right.utf8.elementsEqual(b.right.utf8)
        }
    }

    var body:some View {
        let key = Key(left:block.current,right:block.incoming)
        VStack(spacing:5) {
            HStack(spacing:1) {
                heading(leftTitle,empty:block.current.isEmpty,color:.orange)
                heading(rightTitle,empty:block.incoming.isEmpty,color:LeanBrand.accent)
            }
            if let rows {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(rows.indices,id:\.self) { i in
                            let row = rows[i]
                            HStack(alignment:.top,spacing:1) {
                                cell(row.left,other:row.right,changed:row.changed,color:.orange)
                                cell(row.right,other:row.left,changed:row.changed,color:LeanBrand.accent)
                            }
                        }
                    }
                }.id(key)
            } else if large {
                ScrollView {
                    HStack(alignment:.top,spacing:1) {
                        cell(block.current,other:nil,changed:false,color:.clear)
                        cell(block.incoming,other:nil,changed:false,color:.clear)
                    }
                }
            } else { DelayedProgress() }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .task(id:key) {
                rows = nil
                large = false
                let aligned = await Task.detached(priority:.userInitiated) {
                    ConflictLine.align(key.left,key.right)
                }.value
                guard !Task.isCancelled else { return }
                rows = aligned
                large = aligned == nil
            }
    }

    private func heading(_ title:String,empty:Bool,color:Color) -> some View {
        HStack {
            Circle().fill(color).frame(width:7,height:7)
            Text(title).fontWeight(.medium)
            if empty { Text("Empty side").foregroundStyle(.secondary) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func cell(_ value:String?,other:String?,changed:Bool,color:Color) -> some View {
        var line = AttributedString(value ?? " ")
        if changed, let value, let other, value.utf8.count + other.utf8.count < 8192 {
            let prefix = zip(value,other).prefix(while:{ $0 == $1 }).count
            let a = value.dropFirst(prefix), b = other.dropFirst(prefix)
            let suffix = zip(a.reversed(),b.reversed()).prefix(while:{ $0 == $1 }).count
            let lower = line.characters.index(line.startIndex,offsetBy:prefix)
            let upper = line.characters.index(line.endIndex,offsetBy:-suffix)
            if lower < upper { line[lower..<upper].backgroundColor = color.opacity(0.28) }
        }
        return Text(line).font(.system(size:12,design:.monospaced))
            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            .padding(.horizontal,6).padding(.vertical,3)
            .frame(maxWidth:.infinity,alignment:.topLeading)
            .background(changed && value != nil ? color.opacity(0.12) : Color.secondary.opacity(0.04))
    }
}
