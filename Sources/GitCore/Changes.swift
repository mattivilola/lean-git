import Foundation

public struct Edit: Sendable, Identifiable, Hashable {
    public let path: String
    public let staged: Bool
    public let status: String
    public var id: Data { Data(([staged ? 1 : 0] as [UInt8]) + path.utf8) }
    public static func ==(a: Self, b: Self) -> Bool { a.id == b.id && a.status == b.status }
    public func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(status) }
}

private extension [Edit] {
    var hasConflicts: Bool { contains { $0.status == "Conflict" } }
}

// An index entry that differs from HEAD, in one form for both status and raw diff output.
private func indexRecord(_ fields:[Data], _ path:Data) -> Data {
    Data(fields.joined(separator:[32])) + [0] + path
}

private func parseRawEntries(_ raw:Data, conflicts:Bool = false) throws -> Set<Data> {
    let f = raw.split(separator:0)
    guard f.count.isMultiple(of:2) else { throw GitFailure("Incomplete file list.") }
    var entries = Set<Data>()
    for i in stride(from:0,to:f.count,by:2) {
        let meta = f[i].split(separator:32)
        guard meta.count == 5, meta[0].first == UInt8(ascii:":") else { throw GitFailure("Unsupported change. Inspect it in Git.") }
        // Status lists conflicts separately. One the caller has not seen there appeared after the review.
        if meta[4].elementsEqual("U".utf8) {
            try requireState(conflicts,"Index changed or conflicts exist. Reload and inspect changes.")
            continue
        }
        entries.insert(indexRecord([Data(meta[0].dropFirst())] + meta.dropFirst(),f[i+1]))
    }
    return entries
}

struct WorkingStatus {
    let branch: Reference
    let edits: [Edit]
    let index: Set<Data>
    let submodules: Bool

    init(_ raw:Data) throws {
        var oid = "", head = ""
        var tracked = [(path:Data,edits:[Edit])](), untracked = [Edit]()
        var index = Set<Data>(), submodules = false
        func name(_ bytes:Data) throws -> String {
            guard let file = String(data:bytes,encoding:.utf8), !file.hasSuffix("/") else {
                throw GitFailure("Use Git for nested repositories or unsupported paths.")
            }
            return file
        }
        for row in raw.split(separator:0) {
            // Paths come last and may contain or start with spaces, so splits are counted and empty fields kept.
            func fields(_ count:Int) throws -> [Data] {
                let f = row.split(separator:32,maxSplits:count-1,omittingEmptySubsequences:false)
                guard f.count == count, f[1].count == 2 else { throw GitFailure("Unsupported change. Inspect it in Git.") }
                return f
            }
            switch row.first {
            case UInt8(ascii:"#"):
                let header = String(decoding:row,as:UTF8.self)
                if header.hasPrefix("# branch.oid ") { oid = String(header.dropFirst(13)) }
                if header.hasPrefix("# branch.head ") { head = String(header.dropFirst(14)) }
            case UInt8(ascii:"1"):
                let f = try fields(9)
                let file = try name(f[8])
                var changes = [Edit]()
                for (i,c) in String(decoding:f[1],as:UTF8.self).enumerated() where c != "." {
                    guard "AMDT".contains(c) else { throw GitFailure("Unsupported change. Inspect it in Git.") }
                    changes.append(Edit(path:file,staged:i == 0,status:String(c)))
                }
                tracked.append((f[8],changes))
                if f[1].first != UInt8(ascii:".") { index.insert(indexRecord([f[3],f[4],f[6],f[7],Data(f[1].prefix(1))],f[8])) }
                if f[4].elementsEqual("160000".utf8) { submodules = true }
            case UInt8(ascii:"u"):
                let f = try fields(11)
                tracked.append((f[10],[Edit(path:try name(f[10]),staged:false,status:"Conflict")]))
            case UInt8(ascii:"?"):
                untracked.append(Edit(path:try name(Data(row.dropFirst(2))),staged:false,status:"New"))
            default:
                throw GitFailure("Unsupported change. Inspect it in Git.")
            }
        }
        // Git prints "(null)" when HEAD points at a ref outside refs/heads.
        try requireState(head != "(detached)" && head != "(null)","Choose a local branch first.")
        try requireState(oid != "(initial)","Make the first commit in Git before reviewing changes here.")
        try requireState(isObjectID(oid) && !head.isEmpty,"Incomplete status response.")
        branch = Reference(name:"refs/heads/"+head,oid:oid)
        // Status lists conflicts after other entries. Keep one list in path order.
        edits = tracked.sorted { $0.path.lexicographicallyPrecedes($1.path) }.flatMap(\.edits) + untracked
        self.index = index
        self.submodules = submodules
    }
}

public struct WorkingCopy: Sendable {
    public let branch: Reference
    public let edits: [Edit]
    public var conflicts: Bool { edits.hasConflicts }
    public let stagedPatch: String
    // HEAD plus these entries determine the whole index, so it never has to be listed.
    let index: Set<Data>
    let submodules: Bool
}

public struct EditPreview: Sendable {
    public let edit: Edit
    public let diff: String
    let bytes: Data
    let pieces: [Data]
    // Computed once off the main thread: SwiftUI reads these on every body evaluation.
    public let allowsLines:Bool
    public let hunks:[String]
    public let patch:Patch

    /// Keep the index side of every unselected edit as context, then let Git recount the hunk.
    func singleLine(_ number:Int) throws -> Data {
        try requireState(allowsLines,"Use a whole hunk for this file.")
        let lines = diff.components(separatedBy:"\n")
        let starts = lines.indices.filter { lines[$0].hasPrefix("@@ ") }
        guard lines.indices.contains(number), let start = starts.last(where:{ $0 < number }),
              let first = starts.first, lines[number].first == "+" || lines[number].first == "-" else {
            throw GitFailure("Select one added or removed line.")
        }
        let end = starts.first(where:{ $0 > number }) ?? lines.count-1
        var patch = Array(lines[..<first])
        let header = lines[start].split(separator:" ")
        guard header.count >= 4, let original = header[edit.staged ? 2 : 1].dropFirst().split(separator:",").first,
              let location = Int(original) else { throw GitFailure("Unexpected hunk header.") }
        // Both coordinates reference the current index. Earlier hunks are intentionally absent.
        patch.append("@@ -\(location),1 +\(location),1 @@")
        for i in (start+1)..<end {
            let line = lines[i]
            if i == number || line.first == " " { patch.append(line) }
            else if line.first == (edit.staged ? "+" : "-") { patch.append(" "+line.dropFirst()) }
            else { try requireState(line.first == "+" || line.first == "-","Unsupported line in patch.") }
        }
        return Data((patch.joined(separator:"\n")+"\n").utf8)
    }
}

extension Repository {
    private var diffFlags: [String] {
        ["--no-ext-diff","--no-textconv","--no-color","--no-renames","--full-index","--src-prefix=a/","--dst-prefix=b/","--unified=3"]
    }
    func stagedEntries(_ oid:String, conflicts:Bool = false) throws -> Set<Data> {
        // Status hides intent-to-add files from the index side. Match it.
        try parseRawEntries(run(["diff-index","--cached","--raw","-z","--no-renames","--no-abbrev",
                                 "--ita-invisible-in-index","--ignore-submodules=none",oid,"--"]),conflicts:conflicts)
    }

    // One status reads HEAD, the index and the worktree together, and lists mode and blob ID for every
    // index entry that differs from HEAD.
    public func workingCopy() throws -> WorkingCopy {
        let status = try WorkingStatus(run(["status","--no-renames","--porcelain=v2","--branch","--no-ahead-behind",
                                            "-z","-uall","--ignore-submodules=none"]))
        var patch = Data()
        let conflicts = status.edits.hasConflicts
        if !status.index.isEmpty || conflicts {
            // Pinned to the reported head, then checked against the reported index.
            patch = try run(["diff","--cached"] + diffFlags + [status.branch.oid,"--"],limit:4 << 20)
            try requireState(try stagedEntries(status.branch.oid,conflicts:conflicts) == status.index,"Index changed. Reload changes.")
        }
        return WorkingCopy(branch:status.branch,edits:status.edits,stagedPatch:String(decoding:patch,as:UTF8.self),
                           index:status.index,submodules:status.submodules)
    }

    public func preview(_ edit:Edit, in copy:WorkingCopy) throws -> EditPreview {
        try requireState(copy.edits.contains(edit),"Reload changes to inspect this file.")
        let bytes:Data
        if edit.status == "New" {
            let url = URL(filePath:path).appending(path:edit.path)
            let info = try FileManager.default.attributesOfItem(atPath:url.path)
            try requireState(info[.type] as? FileAttributeType == .typeRegular && ((info[.size] as? NSNumber)?.intValue ?? Int.max) <= (2 << 20),
                             "Only regular new files up to 2 MiB can be previewed.")
            bytes = try run(["diff","--no-index"] + diffFlags + ["--","/dev/null",edit.path],limit:2 << 20,acceptDiff:true)
        } else {
            bytes = try run(["diff"] + diffFlags + (edit.staged ? ["--cached",copy.branch.oid] : []) + ["--",edit.path],limit:2 << 20)
        }
        let diff = String(decoding:bytes,as:UTF8.self)
        var pieces = [Data]()
        if edit.status == "M", !diff.contains("old mode "), !diff.contains("Subproject commit "),
           Data(diff.utf8) == bytes, !diff.contains("Binary files ") {
            let parts = diff.components(separatedBy:"\n@@ ")
            if parts.count > 1 && parts.count <= 501 {
                pieces = parts.dropFirst().map { Data((parts[0] + "\n@@ " + $0 + ($0.hasSuffix("\n") ? "" : "\n")).utf8) }
            }
        }
        return EditPreview(edit:edit,diff:diff,bytes:bytes,pieces:pieces,
                           allowsLines:!pieces.isEmpty && !diff.contains("\\ No newline at end of file") && !diff.contains("\r"),
                           hunks:pieces.map { String(decoding:$0,as:UTF8.self).components(separatedBy:"\n").first { $0.hasPrefix("@@ ") } ?? "" },
                           patch:Patch(diff))
    }

    func withReadyCheckout<T>(_ branch:Reference, _ body:(OperationStore) throws -> T) throws -> T {
        let store = try OperationStore(self)
        return try store.locked {
            try ensureReady(branch)
            try requireState(try pendingIntegration(store) == nil,"Finish recovery before changing this checkout.")
            return try body(store)
        }
    }

    // Callers have just checked that HEAD is still the reviewed commit.
    private func validateCopy(_ copy:WorkingCopy) throws {
        try requireState(try !copy.conflicts && stagedEntries(copy.branch.oid) == copy.index,
                         "Index changed or conflicts exist. Reload and inspect changes.")
        try requireState(!copy.submodules,"Review submodule updates in Git before continuing.")
    }

    /// Returns the checkout as it is after the change.
    @discardableResult
    public func changeIndex(_ copy:WorkingCopy, preview selected:EditPreview, hunk:Int? = nil, line:Int? = nil) throws -> WorkingCopy {
        try withReadyCheckout(copy.branch) { store in
            try validateCopy(copy)
            let edit = selected.edit
            let current = try preview(edit,in:copy)
            try requireState(!current.bytes.isEmpty && current.bytes == selected.bytes,"File changed. Reload and review it again.")
            if hunk != nil || line != nil {
                let piece:Data
                if let line { piece = try current.singleLine(line) }
                else if let hunk, current.pieces.indices.contains(hunk) { piece = current.pieces[hunk] }
                else { throw GitFailure("Select a valid text hunk.") }
                let file = store.checkout.appending(path:UUID().uuidString+".patch")
                try piece.write(to:file,options:.withoutOverwriting)
                defer { try? FileManager.default.removeItem(at:file) }
                let args = ["apply","--cached","--whitespace=nowarn"] + (line == nil ? [] : ["--recount"]) + (edit.staged ? ["--reverse"] : [])
                // Without --reject, apply checks every hunk before it writes the index: all or nothing.
                try action(args + ["--",file.path])
            } else if edit.staged {
                try action(["--literal-pathspecs","restore","--staged","--source="+copy.branch.oid,"--",edit.path])
            } else {
                let flags = edit.status == "New" ? [] : ["--update"]
                try action(["--literal-pathspecs","add"] + flags + ["--",edit.path])
            }
            let fresh = try workingCopy()
            try requireOwner(fresh.branch,copy.branch)
            return fresh
        }
    }

    public func recentMessages(_ branch:Reference) throws -> [String] {
        try verifyOwner(branch)
        return try run(["log","-n","10","--no-show-signature","--no-notes","--format=%B","-z",branch.oid,"--"],limit:1 << 20)
            .split(separator:0).compactMap { String(data:$0,encoding:.utf8)?.trimmingCharacters(in:.newlines) }
    }

    public func commit(_ copy:WorkingCopy, message:String, amend:Bool = false) throws -> String {
        try withReadyCheckout(copy.branch) { store in
            try requireState(!message.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !message.utf8.contains(0) && message.utf8.count < 65536,"Enter a commit message.")
            try validateCopy(copy)
            try requireState(amend || !copy.index.isEmpty,"Stage changes first.")
            let tree = try action(["write-tree"])
            // Comparing the tree itself proves that what gets committed is what was reviewed.
            let entries = try parseRawEntries(run(["diff-tree","-r","--raw","-z","--no-renames","--no-abbrev",
                                                   "--ignore-submodules=none",copy.branch.oid,tree,"--"]))
            try requireState(entries == copy.index,"Index changed. Reload before committing.")
            var parents = copy.branch.oid
            if amend {
                parents = try text(["show","-s","--format=%P",copy.branch.oid])
                try requireState(!parents.contains(" "),"Use Git to amend merge commits.")
                try requireState(try !savedBranches(store).contains { $0.branch.name == copy.branch.name },"Review saved work before amending.")
                try action(["update-ref","refs/lean-git/history/"+UUID().uuidString,copy.branch.oid,""])
            }
            try verifyOwner(copy.branch)
            do { try action(["commit"] + (amend ? ["--amend"] : []) + ["-m",message]) }
            catch {
                if (try? headRef()) != copy.branch { throw GitFailure("HEAD changed during commit. Check history before retrying.") }
                throw GitFailure("No commit created. Check your hooks, signing and Git identity. Your draft is retained.")
            }
            let result = try headRef()
            let actual = try text(["show","-s","--format=%P %T",result.oid])
            try requireState(result.name == copy.branch.name && actual == parents+" "+tree,
                             "HEAD changed or a hook modified the commit. Inspect history before retrying.")
            return result.oid
        }
    }
}
