import Foundation

extension Repository {
    // Limit sparse settings to the two Git processes operating on our private index.
    // "git sparse-checkout set" can change the repository's worktree configuration.
    static let sparseOptions = ["-c","core.sparseCheckout=true","-c","core.sparseCheckoutCone=false"]

    /// A checkout hook or a custom driver can depend on files on disk. Inspect the
    /// interactive configuration (read-only Git commands override core.hooksPath).
    func permitsSparseIntegration(common: String) throws -> Bool {
        let config = try run(["config","--includes","--null","--name-only","--list"],interactive:true)
        for key in config.split(separator:0) {
            let name = String(decoding:key,as:UTF8.self).lowercased()
            if ["core.hookspath","core.sparsecheckout","core.worktree","extensions.partialclone"].contains(name)
                || name.hasPrefix("includeif.") || name.hasPrefix("hook.") || name.hasPrefix("filter.")
                || name.hasSuffix(".promisor") || name.hasSuffix(".driver")
                || (name.hasPrefix("submodule.") && name != "submodule.recurse") { return false }
        }
        let hooks = URL(filePath:common).appending(path:"hooks")
        let manager = FileManager.default
        for file in try manager.contentsOfDirectory(at:hooks,includingPropertiesForKeys:nil)
            where !file.lastPathComponent.hasSuffix(".sample") {
            if manager.isExecutableFile(atPath:file.path) { return false }
        }
        return true
    }

    /// Check the result for unsupported entries and case/normalization collisions,
    /// including directory names. Large or unreadable results use a normal checkout.
    func sparseCandidate(_ tree:String, common:String) throws -> Bool {
        guard try permitsSparseIntegration(common:common) else { return false }
        let listing = try run(["ls-tree","-rtz",tree],limit:8 << 20)
        var paths = Set<String>()
        for entry in listing.split(separator:0) {
            guard !entry.starts(with:"160000 ".utf8), let tab = entry.firstIndex(of:9),
                  let path = String(bytes:entry[(tab+1)...],encoding:.utf8),
                  paths.insert(path.lowercased()).inserted else { return false }
            let name = path.split(separator:"/").last?.lowercased()
            if name == ".gitattributes" || name == ".gitmodules" || name == ".git" { return false }
        }
        return true
    }

    func initializeSparseIntegration(common:String, target:String) throws {
        let state = try ensureReady()
        let directory = URL(filePath:state.paths[0]).resolvingSymlinksInPath()
        let parent = URL(filePath:common).appending(path:"worktrees").resolvingSymlinksInPath()
        try requireState(state.head.name == "HEAD" && state.head.oid == target && state.paths[1] == common &&
                         directory.deletingLastPathComponent().path == parent.path,
                         "Unexpected integration worktree. Check Recovery.")
        let info = directory.appending(path:"info")
        try FileManager.default.createDirectory(at:info,withIntermediateDirectories:true)
        try requireState(info.resolvingSymlinksInPath().path == info.path,"Unexpected sparse checkout directory.")
        try Data("!/*\n".utf8).write(to:info.appending(path:"sparse-checkout"),options:.withoutOverwriting)
        try action(Self.sparseOptions + ["read-tree","-mu","HEAD"])
    }
}
