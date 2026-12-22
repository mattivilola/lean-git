import Foundation
@inline(never)
func scan(_ data: UnsafeRawBufferPointer, _ sep: UInt8, _ offsets: inout [Int]) {
    offsets.removeAll(keepingCapacity: true)
    for i in data.indices where data[i] == sep { offsets.append(i) }
}
let input = FileHandle.standardInput.readDataToEndOfFile()
let separator = UInt8(CommandLine.arguments[1])!
var offsets: [Int] = []
input.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
    for _ in 0..<35 {
        let start = DispatchTime.now().uptimeNanoseconds
        scan(bytes, separator, &offsets)
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        print(elapsed, offsets.count, offsets.reduce(0,+))
    }
}
