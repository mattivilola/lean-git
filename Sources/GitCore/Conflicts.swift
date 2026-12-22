import Foundation

public struct ConflictFile: Sendable {
    public let path: String
    public let base, ours, theirs: String?
    public let working: String
    let bytes: Data
    let mode: Int
    let state: ProgressState
}

extension Repository {
    private func resolvedURL(_ name:String) throws -> URL {
        let root = URL(filePath:path)
        let url = root.appending(path:name)
        try requireState(url.standardizedFileURL.path == path+"/"+name &&
                         url.resolvingSymlinksInPath().path == url.path &&
                         !name.split(separator:"/").contains(where:{ $0.lowercased() == ".git" }),
                         "Resolve nonstandard paths in Git.")
        return url
    }

    private func decodeConflict(_ bytes:Data) throws -> String {
        guard bytes.count <= 2 << 20, !bytes.contains(0), let text = String(data:bytes,encoding:.utf8) else {
            throw GitFailure("Use an external resolver for binary, large or non-UTF-8 files.")
        }
        return text
    }

    public func conflict(_ name:String, state:ProgressState) throws -> ConflictFile {
        try requireState(state.files.contains(where:{ $0.utf8.elementsEqual(name.utf8) }) && !name.isEmpty,
                         "Reload the conflict list.")
        let url = try resolvedURL(name)
        let info = try FileManager.default.attributesOfItem(atPath:url.path)
        try requireState(info[.type] as? FileAttributeType == .typeRegular &&
                         ((info[.size] as? NSNumber)?.intValue ?? Int.max) <= (2 << 20),"Use an external resolver for special or large files.")
        let bytes = try Data(contentsOf:url)
        let work = try decodeConflict(bytes)
        let entries = try run(["ls-files","-u","-z","--",name])
        var stages = [String:String]()
        for row in entries.split(separator:0) {
            guard let tab = row.firstIndex(of:9), row[(tab+1)...].elementsEqual(name.utf8) else {
                throw GitFailure("Conflict path changed.")
            }
            let fields = String(decoding:row[..<tab],as:UTF8.self).split(separator:" ")
            try requireState(fields.count == 3 && ["100644","100755"].contains(fields[0]),"Resolve links and submodules externally.")
            stages[String(fields[2])] = try decodeConflict(run(["cat-file","blob",String(fields[1])],limit:2 << 20))
        }
        try requireState(!stages.isEmpty,"No unmerged entries remain.")
        return ConflictFile(path:name,base:stages["1"],ours:stages["2"],theirs:stages["3"],working:work,
                            bytes:bytes,mode:(info[.posixPermissions] as? NSNumber)?.intValue ?? 0o600,state:state)
    }

    public func resolve(_ file:ConflictFile, result:String) throws {
        let store = try OperationStore(self)
        try store.locked {
            try requireState(try root() == self,"Open the checkout root.")
            try requireState(try pendingIntegration(store) == nil,"Review the pending integration first.")
            try requireState(try progress() == file.state,"The operation or index changed. Reload the conflicts.")
            let url = try resolvedURL(file.path)
            let data = Data(result.utf8)
            _ = try decodeConflict(data)
            try requireState(!result.split(whereSeparator:\.isNewline).contains { line in
                ["<<<<<<<","=======",">>>>>>>","|||||||"].contains { line.hasPrefix($0) }
            },"Remove all conflict markers before staging.")
            let current = try conflict(file.path,state:file.state)
            try requireState(file.bytes == current.bytes && file.mode == current.mode,"The file changed on disk. Reload it first.")
            let backup = store.checkout.appending(path:"conflict-"+UUID().uuidString)
            try file.bytes.write(to:backup,options:.withoutOverwriting)
            try requireState(try Data(contentsOf:url) == current.bytes,"The file changed again.")
            if data != current.bytes {
                try data.write(to:url,options:.atomic)
                try FileManager.default.setAttributes([.posixPermissions:file.mode],ofItemAtPath:url.path)
            }
            do {
                try requireState(try Data(contentsOf:url) == data,"Content changed.")
                try action(["--literal-pathspecs","add","--",file.path])
                try requireState(try run(["ls-files","-u","-z","--",file.path]).isEmpty,"Conflict is still open.")
            } catch {
                throw GitFailure("Inspect the worktree and index before retrying. Original file saved at "+backup.path)
            }
        }
    }
}
