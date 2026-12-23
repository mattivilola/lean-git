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
    // By bytes, like Edit.id: two spellings of one name can be two files.
    var files: Int { Set(map { Data($0.path.utf8) }).count }
}

// A larger staged patch is cut short for display.
private let stagedPatchLimit = 4 << 20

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

    let tracking: Tracking?
    init(_ raw:Data, includeTracking:Bool = false) throws {
        var upstream:String?
        var counts:(Int,Int)?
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
                if includeTracking, header.hasPrefix("# branch.upstream ") {
                    upstream = String(header.dropFirst("# branch.upstream ".count))
                }
                if includeTracking, header.hasPrefix("# branch.ab ") {
                    let values = header.dropFirst("# branch.ab ".count).split(separator:" ")
                    guard values.count == 2, values[0].first == "+", values[1].first == "-",
                          let ahead = Int(values[0].dropFirst()), let behind = Int(values[1].dropFirst()),
                          ahead >= 0, behind >= 0 else { throw GitFailure("Incomplete upstream counts.") }
                    counts = (ahead,behind)
                }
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
        // With --ahead-behind, a named upstream without an ab record is gone.
        tracking = upstream.map { Tracking(upstream:$0,ahead:counts?.0 ?? 0,behind:counts?.1 ?? 0,gone:counts == nil) }
        branch = Reference(name:"refs/heads/"+head,oid:oid)
        // Status lists conflicts after other entries. Keep one list in path order.
        edits = tracked.sorted { $0.path.lexicographicallyPrecedes($1.path) }.flatMap(\.edits) + untracked
        self.index = index
        self.submodules = submodules
    }
}

public struct WorkingCopy: Sendable, Equatable {
    public let branch: Reference
    public let edits: [Edit]
    public var conflicts: Bool { edits.hasConflicts }
    public let stagedPatch: String
    /// False when the staged patch was too large to read whole, so it cannot count as reviewed.
    public let stagedPatchComplete: Bool
    // HEAD plus these entries determine the whole index, so it never has to be listed.
    let index: Set<Data>
    let submodules: Bool

    public var files: Int { edits.files }

    public func overview(tracking:Tracking?) -> Overview { Overview(files:files,conflicts:conflicts,tracking:tracking) }

    /// Whether a review of what is staged still describes this copy.
    public func sameIndex(as other:WorkingCopy) -> Bool {
        branch == other.branch && index == other.index && conflicts == other.conflicts
    }

    /// The edit to show after `handled`, all from one side of `old`, were staged or unstaged.
    public func following(_ handled:[Edit], in old:WorkingCopy) -> Edit? {
        let present = Dictionary(edits.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        // A file that was only partly moved keeps the selection.
        if handled.count == 1, let same = present[handled[0].id] { return same }
        let done = Set(handled.map(\.id))
        let positions = old.edits.indices.filter { done.contains(old.edits[$0].id) }
        guard let first = positions.first, let last = positions.last else { return nil }
        func remaining(_ edit:Edit) -> Edit? { edit.staged == old.edits[first].staged ? present[edit.id] : nil }
        return old.edits[(last+1)...].lazy.compactMap(remaining).first
            ?? old.edits[..<first].reversed().lazy.compactMap(remaining).first
    }
}

public struct Tracking: Sendable, Equatable {
    public let upstream: String
    public let ahead, behind: Int
    /// The upstream is configured but no longer exists.
    public let gone: Bool
}

/// What a tab that is not open needs for its badges.
public struct Overview: Sendable, Equatable {
    public let files: Int
    public let conflicts: Bool
    public let tracking: Tracking?
}

/// A binary diff or clean filter can hide a change to the actual working file.
struct FileStamp: Sendable, Equatable {
    let inode, size, mode: UInt64
    let modified: Date

    init?(_ file:URL) {
        guard let info = try? FileManager.default.attributesOfItem(atPath:file.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let inode = info[.systemFileNumber] as? NSNumber, let size = info[.size] as? NSNumber,
              let mode = info[.posixPermissions] as? NSNumber, let modified = info[.modificationDate] as? Date else { return nil }
        self.inode = inode.uint64Value
        self.size = size.uint64Value
        self.mode = mode.uint64Value
        self.modified = modified
    }
}

public struct EditPreview: Sendable {
    public let edit: Edit
    public let diff: String
    let bytes: Data
    let pieces: [Data]
    let stamp: FileStamp?
    public var canDiscard: Bool {
        !edit.staged && !bytes.isEmpty && (edit.status == "D" ||
            (stamp != nil && (edit.status == "M" || edit.status == "New")))
    }
    // Computed once off the main thread: SwiftUI reads these on every body evaluation.
    public let allowsLines:Bool
    public let hunks:[String]
    public let patch:Patch

    /// Staging compares these bytes, so an equal decoded diff is not enough to keep a preview.
    public func matches(_ other:EditPreview) -> Bool { edit == other.edit && bytes == other.bytes && stamp == other.stamp }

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
        let status = try workingStatus()
        var patch = Data()
        let conflicts = status.edits.hasConflicts
        if !status.index.isEmpty || conflicts {
            // Pinned to the reported head, then checked against the reported index.
            patch = try run(["diff","--cached"] + diffFlags + [status.branch.oid,"--"],limit:stagedPatchLimit,preview:true)
            try requireState(try stagedEntries(status.branch.oid,conflicts:conflicts) == status.index,"Index changed. Reload changes.")
        }
        // A cut patch is the limit plus a note, so only a whole one fits within it.
        return WorkingCopy(branch:status.branch,edits:status.edits,stagedPatch:String(decoding:patch,as:UTF8.self),
                           stagedPatchComplete:patch.count <= stagedPatchLimit,index:status.index,submodules:status.submodules)
    }

    private func workingStatus(includeTracking:Bool = false) throws -> WorkingStatus {
        try WorkingStatus(run(["status","--no-renames","--porcelain=v2","--branch",
                               includeTracking ? "--ahead-behind" : "--no-ahead-behind",
                               "-z","-uall","--ignore-submodules=none"]),includeTracking:includeTracking)
    }

    /// Nil when the branch has no upstream.
    public func tracking(_ branch:Reference) throws -> Tracking? {
        let rows = try text(["for-each-ref","--format=%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)",branch.name])
        // The pattern also matches refs below this name, so take only the exact one.
        guard let row = rows.split(separator:"\n").map({ $0.split(separator:"\0",omittingEmptySubsequences:false) })
            .first(where:{ $0.count == 3 && $0[0].utf8.elementsEqual(branch.name.utf8) }) else {
            throw GitFailure("That branch no longer exists. Refresh and try again.")
        }
        guard !row[1].isEmpty else { return nil }
        let gone = row[2] == "gone"
        var ahead = 0, behind = 0
        for part in gone || row[2].isEmpty ? [] : String(row[2]).components(separatedBy:", ") {
            let words = part.split(separator:" ")
            guard words.count == 2, let count = Int(words[1]), words[0] == "ahead" || words[0] == "behind" else {
                throw GitFailure("Unexpected upstream status from Git.")
            }
            if words[0] == "ahead" { ahead = count } else { behind = count }
        }
        return Tracking(upstream:String(row[1]),ahead:ahead,behind:behind,gone:gone)
    }

    public func overview() throws -> Overview {
        let status = try workingStatus(includeTracking:true)
        return Overview(files:status.edits.files,conflicts:status.edits.hasConflicts,tracking:status.tracking)
    }

    public func preview(_ edit:Edit, in copy:WorkingCopy) throws -> EditPreview {
        try requireState(copy.edits.contains(edit),"Reload changes to inspect this file.")
        let bytes:Data
        let url = URL(filePath:path).appending(path:edit.path)
        let stamp = edit.staged ? nil : FileStamp(url)
        if edit.status == "New" {
            try requireState((stamp?.size ?? UInt64.max) <= (2 << 20),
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
        return EditPreview(edit:edit,diff:diff,bytes:bytes,pieces:pieces,stamp:stamp,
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

    // Staging and discard check the reviewed index before writing and read the result back.
    private func editCopy(_ copy:WorkingCopy, _ write:(OperationStore) throws -> Void) throws -> WorkingCopy {
        try withReadyCheckout(copy.branch) { store in
            try validateCopy(copy)
            try write(store)
            let fresh = try workingCopy()
            try requireOwner(fresh.branch,copy.branch)
            return fresh
        }
    }

    // Input for Git that must not be on the command line. It lives only as long as the call.
    private func withInput(_ data:Data, _ suffix:String, _ store:OperationStore, _ body:(String) throws -> Void) throws {
        let file = store.checkout.appending(path:UUID().uuidString+suffix)
        try data.write(to:file,options:.withoutOverwriting)
        defer { try? FileManager.default.removeItem(at:file) }
        try body(file.path)
    }

    public func discardedFiles() throws -> URL {
        try OperationStore(self).checkout.appending(path:"Discarded")
    }

    /// Discard only the reviewed worktree side. Never replace the index or use a blanket clean.
    @discardableResult
    public func discard(_ copy:WorkingCopy, preview selected:EditPreview, hunk:Int? = nil) throws -> WorkingCopy {
        try editCopy(copy) { store in
            let edit = selected.edit
            try requireState(selected.canDiscard && copy.edits.contains(edit),"Select an unstaged file to discard.")
            if let hunk { try requireState(selected.pieces.indices.contains(hunk),"Select a valid text hunk.") }
            let file = URL(filePath:path).appending(path:edit.path)
            let parent = file.deletingLastPathComponent()
            try requireState(parent.resolvingSymlinksInPath().path == parent.path,"Check this path for symbolic links.")
            let status = try workingStatus()
            try requireOwner(status.branch,copy.branch)
            try requireState(status.index == copy.index && !status.submodules && !status.edits.hasConflicts &&
                             status.edits.contains(edit),"Changes moved. Review them again.")
            let current = try preview(edit,in:copy)
            try requireState(selected.matches(current),"File changed. Review it again before discarding.")
            if edit.status == "D" {
                // Without --force, a concurrent replacement cannot be overwritten.
                try action(["--literal-pathspecs","checkout-index","--",edit.path])
                return
            }
            let manager = FileManager.default
            let backup = store.checkout.appending(path:"Discarded/"+UUID().uuidString+"/"+edit.path)
            try manager.createDirectory(at:backup.deletingLastPathComponent(),withIntermediateDirectories:true,
                                        attributes:[.posixPermissions:0o700])
            try requireState(FileStamp(file) == selected.stamp,"File changed. Review it again before discarding.")
            if edit.status == "New" {
                try manager.moveItem(at:file,to:backup)
                return
            }
            try manager.copyItem(at:file,to:backup)
            try requireState(manager.contentsEqual(atPath:file.path,andPath:backup.path) && FileStamp(file) == selected.stamp,
                             "Could not verify the recovery copy. Review the file again.")
            try verifyOwner(copy.branch)
            try validateCopy(copy)
            if let hunk {
                try withInput(current.pieces[hunk],".patch",store) {
                    try action(["apply","--reverse","--whitespace=nowarn","--",$0])
                }
            } else {
                try action(["--literal-pathspecs","checkout-index","--force","--",edit.path])
            }
        }
    }

    /// Returns the checkout as it is after the change.
    @discardableResult
    public func changeIndex(_ copy:WorkingCopy, preview selected:EditPreview, hunk:Int? = nil, line:Int? = nil) throws -> WorkingCopy {
        try editCopy(copy) { store in
            let edit = selected.edit
            let current = try preview(edit,in:copy)
            try requireState(!current.bytes.isEmpty && current.bytes == selected.bytes,"File changed. Reload and review it again.")
            if hunk != nil || line != nil {
                let piece:Data
                if let line { piece = try current.singleLine(line) }
                else if let hunk, current.pieces.indices.contains(hunk) { piece = current.pieces[hunk] }
                else { throw GitFailure("Select a valid text hunk.") }
                let args = ["apply","--cached","--whitespace=nowarn"] + (line == nil ? [] : ["--recount"]) + (edit.staged ? ["--reverse"] : [])
                // Without --reject, apply checks every hunk before it writes the index: all or nothing.
                try withInput(piece,".patch",store) { try action(args + ["--",$0]) }
            } else if edit.staged {
                try action(["--literal-pathspecs","restore","--staged","--source="+copy.branch.oid,"--",edit.path])
            } else {
                let flags = edit.status == "New" ? [] : ["--update"]
                try action(["--literal-pathspecs","add"] + flags + ["--",edit.path])
            }
        }
    }

    /// Stages or unstages whole files from one side. Unlike a single reviewed edit, no preview is
    /// compared: each file is staged as it is now.
    @discardableResult
    public func changeIndex(_ copy:WorkingCopy, edits:[Edit]) throws -> WorkingCopy {
        guard let staged = edits.first?.staged else { throw GitFailure("Select files first.") }
        try requireState(edits.allSatisfy { $0.staged == staged },"Stage and unstage files separately.")
        let listed = Set(copy.edits)
        try requireState(edits.allSatisfy(listed.contains),"Reload changes to stage these files.")
        try requireState(!edits.hasConflicts,"Resolve conflicts before staging.")
        return try editCopy(copy) { store in
            func write(_ command:[String], _ group:[Edit]) throws {
                guard !group.isEmpty else { return }
                // NUL-separated, so any name is read as is. Thousands of names would not fit as arguments.
                try withInput(Data(group.map { $0.path+"\0" }.joined().utf8),".paths",store) {
                    try action(["--literal-pathspecs"] + command + ["--pathspec-from-file="+$0,"--pathspec-file-nul"])
                }
            }
            if staged { return try write(["restore","--staged","--source="+copy.branch.oid],edits) }
            let new = edits.filter { $0.status == "New" }
            // Git would add everything inside a path that has since become a directory.
            for edit in new {
                var info = stat()
                try requireState(lstat(path+"/"+edit.path,&info) == 0 && [S_IFREG,S_IFLNK].contains(info.st_mode & S_IFMT),
                                 "File changed. Reload and review it again.")
            }
            try write(["add","--update"],edits.filter { $0.status != "New" })
            try write(["add"],new)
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
            try requireState(copy.stagedPatchComplete,"The staged patch is too large to review here. Unstage files or commit in Git.")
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
