import Foundation

public struct Edit: Sendable, Identifiable, Hashable {
    public let path: String
    public let staged: Bool
    public let status: String
    public var id: Data { Data(([staged ? 1 : 0] as [UInt8]) + path.utf8) }
    public static func ==(a: Self, b: Self) -> Bool { a.id == b.id && a.status == b.status }
    public func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(status) }

    static func parse(_ raw:Data) throws -> [Edit] {
        var edits = [Edit]()
        for row in raw.split(separator:0) {
            guard row.count > 3, row.dropFirst(2).first == 32,
                  let file = String(data:row.dropFirst(3),encoding:.utf8), !file.hasSuffix("/") else {
                throw GitFailure("Use Git for nested repositories or unsupported paths.")
            }
            let xy = String(decoding:row.prefix(2),as:UTF8.self)
            if ["DD","AU","UD","UA","DU","AA","UU"].contains(xy) {
                edits.append(Edit(path:file,staged:false,status:"Conflict"))
            } else if xy == "??" {
                edits.append(Edit(path:file,staged:false,status:"New"))
            } else {
                for (i,c) in xy.enumerated() where c != " " {
                    guard "AMDT".contains(c) else { throw GitFailure("Unsupported change. Inspect it in Git.") }
                    edits.append(Edit(path:file,staged:i == 0,status:String(c)))
                }
            }
        }
        return edits
    }
}

public struct WorkingCopy: Sendable {
    public let branch: Reference
    public let edits: [Edit]
    public var conflicts: Bool { edits.contains { $0.status == "Conflict" } }
    public let stagedPatch: String
    let index: Data
    let patch: Data
}

public struct EditPreview: Sendable {
    public let edit: Edit
    public let diff: String
    let bytes: Data
    let pieces: [Data]
    public var hunks:[String] {
        pieces.map { String(decoding:$0,as:UTF8.self).components(separatedBy:"\n").first { $0.hasPrefix("@@ ") } ?? "" }
    }
}

extension Repository {
    private var diffFlags: [String] {
        ["--no-ext-diff","--no-textconv","--no-color","--no-renames","--full-index","--src-prefix=a/","--dst-prefix=b/","--unified=3"]
    }
    private func indexEntries() throws -> Data { try run(["ls-files","--stage","-z"]) }

    public func workingCopy() throws -> WorkingCopy {
        let branch = try headRef()
        let index = try indexEntries()
        let edits = try Edit.parse(run(["status","--no-renames","--porcelain=v1","-z","-uall","--ignore-submodules=none"]))
        let patch = try run(["diff","--cached"] + diffFlags + [branch.oid,"--"],limit:4 << 20)
        try verifyOwner(branch)
        try requireState(try indexEntries() == index,"Index changed. Reload changes.")
        return WorkingCopy(branch:branch,edits:edits,stagedPatch:String(decoding:patch,as:UTF8.self),index:index,patch:patch)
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
        return EditPreview(edit:edit,diff:diff,bytes:bytes,pieces:pieces)
    }

    func withReadyCheckout<T>(_ branch:Reference, _ body:(OperationStore) throws -> T) throws -> T {
        let store = try OperationStore(self)
        return try store.locked {
            try ensureReady()
            try verifyOwner(branch)
            try requireState(try pendingIntegration() == nil,"Finish recovery before changing this checkout.")
            return try body(store)
        }
    }

    private func validateCopy(_ copy:WorkingCopy) throws {
        let now = try workingCopy()
        for entry in now.index.split(separator:0) where entry.starts(with:"160000 ".utf8) {
            guard let separator = entry.firstIndex(of:9) else { throw GitFailure("Cannot check submodule.") }
            let name = entry[entry.index(after:separator)...]
            try requireState(!now.edits.contains { name.elementsEqual($0.path.utf8) },"Review submodule updates in Git before continuing.")
        }
        try requireState(!now.conflicts && now.branch == copy.branch && now.index == copy.index && now.patch == copy.patch,
                         "Index changed or conflicts exist. Reload and inspect changes.")
    }

    public func changeIndex(_ copy:WorkingCopy, preview selected:EditPreview, hunk:Int? = nil) throws {
        try withReadyCheckout(copy.branch) { store in
            try validateCopy(copy)
            let edit = selected.edit
            let current = try preview(edit,in:copy)
            try requireState(!current.bytes.isEmpty && current.bytes == selected.bytes,"File changed. Reload and review it again.")
            if let hunk {
                try requireState(current.pieces.indices.contains(hunk),"Select a valid text hunk.")
                let file = store.checkout.appending(path:UUID().uuidString+".patch")
                try current.pieces[hunk].write(to:file,options:.withoutOverwriting)
                defer { try? FileManager.default.removeItem(at:file) }
                let args = ["apply","--cached","--whitespace=nowarn"] + (edit.staged ? ["--reverse"] : [])
                try action(args + ["--check","--",file.path])
                try action(args + ["--",file.path])
            } else if edit.staged {
                try action(["--literal-pathspecs","restore","--staged","--source="+copy.branch.oid,"--",edit.path])
            } else {
                let flags = edit.status == "New" ? [] : ["--update"]
                try action(["--literal-pathspecs","add"] + flags + ["--",edit.path])
            }
            try verifyOwner(copy.branch)
        }
    }

    public func commit(_ copy:WorkingCopy, message:String) throws -> String {
        try withReadyCheckout(copy.branch) { _ in
            try requireState(!message.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !message.utf8.contains(0) && message.utf8.count < 65536,"Enter a commit message.")
            try validateCopy(copy)
            try requireState(!copy.patch.isEmpty,"Stage changes first.")
            let tree = try action(["write-tree"])
            try requireState(try indexEntries() == copy.index,"Index changed. Reload before committing.")
            try verifyOwner(copy.branch)
            do { try action(["commit","-m",message]) }
            catch {
                if (try? headRef()) != copy.branch { throw GitFailure("HEAD changed during commit. Check history before retrying.") }
                throw GitFailure("No commit created. Check your hooks, signing and Git identity. Your draft is retained.")
            }
            let result = try headRef()
            let actual = try text(["show","-s","--format=%P %T",result.oid])
            try requireState(result.name == copy.branch.name && actual == copy.branch.oid+" "+tree,
                             "HEAD changed or a hook modified the commit. Inspect history before retrying.")
            return result.oid
        }
    }
}
