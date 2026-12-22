/// Reorder existing tabs by identity. A drag may outlive either tab.
public enum RepositoryOrder {
    public static func move<T: Identifiable>(_ items:inout [T], id:T.ID, relativeTo target:T.ID, after:Bool) {
        guard id != target, let from = items.firstIndex(where:{ $0.id == id }),
              let to = items.firstIndex(where:{ $0.id == target }) else { return }
        let destination = to + (after ? 1 : 0) - (from < to ? 1 : 0)
        guard destination != from else { return }
        let tab = items.remove(at:from)
        items.insert(tab,at:destination)
    }
}
