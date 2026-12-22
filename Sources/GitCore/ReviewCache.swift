import Foundation

/// Committed file lists and patches. Commits are immutable, but Git configuration can change
/// how they are rendered, so an explicit refresh empties the cache.
@MainActor public final class ReviewCache {
    private final class Files { let value:[Change]; init(_ value:[Change]) { self.value = value } }
    private final class Diff { let value:Patch; init(_ value:Patch) { self.value = value } }
    private let lists = NSCache<NSString,Files>()
    private let patches = NSCache<NSString,Diff>()

    public init() {
        lists.countLimit = 512
        lists.totalCostLimit = 50_000
        patches.countLimit = 128
        patches.totalCostLimit = 8 << 20
    }
    public func files(_ repo:Repository,_ before:String?,_ after:String) -> [Change]? {
        lists.object(forKey:key(repo,before,after))?.value
    }
    public func store(files:[Change],_ repo:Repository,_ before:String?,_ after:String) {
        lists.setObject(Files(files),forKey:key(repo,before,after),cost:max(1,files.count))
    }
    public func patch(_ repo:Repository,_ before:String?,_ after:String,_ file:String) -> Patch? {
        patches.object(forKey:key(repo,before,after,file))?.value
    }
    public func store(patch:Patch,_ repo:Repository,_ before:String?,_ after:String,_ file:String) {
        let cost = max(1,patch.cacheCost)
        guard cost <= 1 << 20 else { return }
        patches.setObject(Diff(patch),forKey:key(repo,before,after,file),cost:cost)
    }
    public func removeAll() {
        lists.removeAllObjects()
        patches.removeAllObjects()
    }
    private func key(_ repo:Repository,_ before:String?,_ after:String,_ file:String? = nil) -> NSString {
        ([repo.path,before ?? "",after] + (file.map { [$0] } ?? [])).joined(separator:"\0") as NSString
    }
}
