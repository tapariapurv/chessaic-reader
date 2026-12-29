import Foundation

/// Bounds-checked view over a memory-mapped file. Out-of-range reads give 0, so damaged files cannot crash the app.
public struct Bytes: @unchecked Sendable {
    let owner: NSData
    let base: UnsafeRawPointer
    public let count: Int

    init(owner: NSData, base: UnsafeRawPointer, count: Int) { self.owner = owner; self.base = base; self.count = count }

    public init(_ data: Data) {
        let d = data as NSData
        self.init(owner: d, base: d.bytes, count: d.length)
    }
    public init(_ a: [UInt8]) { self.init(Data(a)) }
    public init(file: URL) throws {
        self.init(owner: try NSData(contentsOf: file, options: .alwaysMapped))
    }
    init(owner: NSData) { self.init(owner: owner, base: owner.bytes, count: owner.length) }

    @inline(__always) public func u8(_ i: Int) -> Int {
        i >= 0 && i < count ? Int(base.load(fromByteOffset: i, as: UInt8.self)) : 0
    }
    public func be16(_ i: Int) -> Int { u8(i) << 8 | u8(i + 1) }
    public func be24(_ i: Int) -> Int { u8(i) << 16 | u8(i + 1) << 8 | u8(i + 2) }
    public func be32(_ i: Int) -> Int { be16(i) << 16 | be16(i + 2) }
    public func le16(_ i: Int) -> Int { u8(i + 1) << 8 | u8(i) }
    public func le32(_ i: Int) -> Int { le16(i + 2) << 16 | le16(i) }
    public func le64(_ i: Int) -> Int { le32(i + 4) << 32 | le32(i) }
    public func le32s(_ i: Int) -> Int { Int(Int32(truncatingIfNeeded: le32(i))) }

    public func slice(_ from: Int, _ n: Int) -> Bytes {
        let a = min(max(from, 0), count), l = min(max(n, 0), count - a)
        return Bytes(owner: owner, base: base + a, count: l)
    }
    public func from(_ i: Int) -> Bytes { slice(i, count - i) }
    public var array: [UInt8] { Array(UnsafeRawBufferPointer(start: base, count: count)) }
    public var data: Data { Data(bytes: base, count: count) }
    /// NUL-terminated text of at most n bytes.
    public func text(_ i: Int, _ n: Int) -> String { cbText(slice(i, n)) }
}

/// ChessBase text: UTF-8 when valid, else Windows-1252; figurine bytes become piece letters.
public func cbText(_ b: Bytes, stopAtNul: Bool = true) -> String {
    var a = b.array
    if stopAtNul, let z = a.firstIndex(of: 0) { a.removeSubrange(z...) }
    if let s = String(validatingUTF8: a.map { CChar(bitPattern: $0) } + [0]), !a.contains(0) { return s }
    return String(a.map { c -> Character in
        switch c {
        case 0xA2: return "K"; case 0xA3: return "Q"; case 0xA4: return "N"
        case 0xA5: return "B"; case 0xA6: return "R"; case 0xA7: return "P"
        default: return cp1252[Int(c)]
        }
    })
}

private let cp1252: [Character] = (0..<256).map { i in
    String(data: Data([UInt8(i)]), encoding: .windowsCP1252)?.first ?? "?"
}

public struct CBError: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}
