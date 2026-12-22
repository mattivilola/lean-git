import Foundation

public struct Attribution: Identifiable, Sendable {
    public let id: Int
    public let commit: String
    public let author: String
    public let date: Date
    public let subject: String
    public let content: String
}

extension Repository {
    private func checkFile(_ file:String, at oid:String) throws {
        try requireState([40,64].contains(oid.count) && oid.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
                         && !file.isEmpty && !file.hasPrefix("/") && !file.utf8.contains(0),"Choose a file at a committed revision.")
    }
    public func fileHistory(_ file:String, at oid:String) throws -> [Commit] {
        try checkFile(file,at:oid)
        let bytes = try run(["log","--follow","--no-show-signature","--no-notes","--no-decorate",
                             "--format=%H%x00%P%x00%an%x00%at%x00%s","-z","-n","300",oid,"--",file])
        return try Commit.parse(bytes)
    }
    public func attribution(_ file:String, at oid:String) throws -> [Attribution] {
        try checkFile(file,at:oid)
        let data = try run(["blame","--no-textconv","--line-porcelain",oid,"--",file],limit:12 << 20)
        guard !data.contains(0),String(data:data,encoding:.utf8) != nil else {
            throw GitFailure("Blame is available for UTF-8 text files.")
        }
        var result = [Attribution]()
        var hash = "", author = "", subject = ""
        var time:Double = 0
        for line in data.split(separator:10) {
            if hash.isEmpty {
                hash = String(decoding:line.prefix(oid.count),as:UTF8.self)
                try requireState(hash.count == oid.count && hash.allSatisfy(\.isHexDigit),"Unexpected blame record.")
            } else if line.first == 9 {
                let content = String(decoding:line.dropFirst(),as:UTF8.self)
                result.append(Attribution(id:result.count+1,commit:hash,author:author,date:Date(timeIntervalSince1970:time),
                                          subject:subject,content:content))
                hash = ""
                try Task.checkCancellation()
            } else if line.starts(with:"author ".utf8) { author = String(decoding:line.dropFirst(7),as:UTF8.self) }
            else if line.starts(with:"author-time ".utf8) { time = Double(String(decoding:line.dropFirst(12),as:UTF8.self)) ?? 0 }
            else if line.starts(with:"summary ".utf8) { subject = String(decoding:line.dropFirst(8),as:UTF8.self) }
        }
        try requireState(hash.isEmpty,"Incomplete blame record.")
        return result
    }
    public func lookupCommit(_ oid:String) throws -> Commit {
        try checkFile("revision",at:oid)
        guard let commit = try history(tips:[oid],count:1).first,commit.id == oid else { throw GitFailure("Commit unavailable.") }
        return commit
    }
}
