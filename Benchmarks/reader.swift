import Foundation
import GitCore

@main enum Bench {
    static func main() async throws {
        let path = CommandLine.arguments[1]
        try await Task.detached {
            let repo = Repository(path)
            let snapshot = try repo.snapshot()
            guard let source = snapshot.refs.first(where: { $0.name == "refs/heads/staging" }),
                  let target = snapshot.refs.first(where: { $0.name == "refs/heads/master" }) else {
                throw GitFailure("Use the generated atlas-desktop fixture.")
            }
            let review = try repo.compare(source, into:target)
            var values: [String:[Double]] = [:]
            func measure(_ key:String, _ work:() throws -> Void) rethrows {
                let t = DispatchTime.now().uptimeNanoseconds
                try work()
                values[key,default:[]].append(Double(DispatchTime.now().uptimeNanoseconds-t)/1e6)
            }
            for _ in 0..<30 {
                try measure("snapshot") { _ = try repo.snapshot() }
                try measure("comparison") { _ = try repo.compare(source, into:target) }
                try measure("file list") { _ = try repo.changes(from:review.base,to:source.oid) }
                try measure("patch") { _ = try repo.patch(from:review.base,to:source.oid,path:review.files[0].path) }
                measure("lanes") { precondition(Lane.layout(snapshot.commits).count == snapshot.commits.count) }
            }
            for key in values.keys.sorted() {
                let seq = values[key]!.sorted()
                print(key,String(format:"median %.3f ms, p95 %.3f ms, worst %.3f ms",(seq[14]+seq[15])/2,seq[28],seq[29]))
            }
        }.value
    }
}
