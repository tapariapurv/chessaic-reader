import Foundation

private let languages = [42: 0, 53: 1, 49: 2, 43: 3, 70: 4, 103: 5, 117: 6, 116: 7]   // nation -> English, German, French, Spanish, …

/// Parses consecutive .cba items: i24 position, type, u16 size including this 6-byte head.
func parseItems(_ b: Bytes, from: Int = 0, _ f: (Int, Annotation) -> Void) {
    var p = from
    while p + 6 <= b.count {
        let raw = b.be24(p), pos = raw >= 0x800000 ? -1 : raw, size = b.be16(p + 4)
        guard size >= 6, p + size <= b.count else { return }
        f(pos, parseItem(b.u8(p + 3), b.slice(p + 6, size - 6)))
        p += size
    }
}

func parseItem(_ kind: Int, _ d: Bytes) -> Annotation {
    switch kind {
    case 0x02, 0x82:
        return .text(cbText(d.from(2)), lang: languages[d.u8(1)] ?? 0, before: kind == 0x82)
    case 0x03: return .symbols((0..<d.count).map(d.u8).filter { $0 != 0 })
    case 0x04: return .squares(stride(from: 0, to: d.count - 1, by: 2).map { (d.u8($0), (d.u8($0 + 1) - 1) & 63) })
    case 0x05: return .arrows(stride(from: 0, to: d.count - 2, by: 3).map { (d.u8($0), (d.u8($0 + 1) - 1) & 63, (d.u8($0 + 2) - 1) & 63) })
    case 0x07: return .spent(h: d.u8(0), m: d.u8(1), s: d.u8(2))
    case 0x09: return parseTraining(d).map { .training($0) } ?? .other(kind: kind, bytes: d.array)
    case 0x0a, 0x0b, 0x20: return .media(kind: kind, path: mediaPath(d))
    case 0x16, 0x17: return .clock(white: kind == 0x16, centis: d.be32(0))
    case 0x18: return .critical(d.u8(0))
    case 0x1c:
        let n = d.u8(2)
        return .link(url: d.text(3, n), title: d.text(4 + n, d.u8(3 + n)))
    case 0x21: return .eval(value: Int(Int16(truncatingIfNeeded: d.le16(0))), kind: d.le16(2), depth: d.le16(4))
    case 0x22: return .medals(d.be32(0))
    case 0x23: return .color(d.be32(0))
    case 0x25: return .videoTime(d.be32(0))
    default: return .other(kind: kind, bytes: d.array)
    }
}

/// Media items store a file name among binary fields; take the longest printable run.
private func mediaPath(_ d: Bytes) -> String {
    let runs = d.array.split { $0 < 32 }
    return runs.max { $0.count < $1.count }.map { cbText(Bytes(Array($0))) } ?? ""
}

private func parseTraining(_ d: Bytes) -> Training? {
    guard d.u8(0) == 1, d.u8(1) == 0 else { return nil }
    let kind = d.u8(2)
    var t = Training(), p = 11
    t.seconds = d.le32s(5); t.points = d.le16(9)
    func list() -> [String] {
        let n = d.le16(p); p += 2
        var out: [(Int, String)] = []
        for _ in 0..<min(n, 64) where p < d.count {
            let l = d.le16(p + 2); out.append((d.le16(p), d.text(p + 4, l))); p += 4 + l
        }
        let en = out.filter { $0.0 == 0 || $0.0 == 42 }
        return (en.isEmpty ? out : en).map(\.1).filter { !$0.isEmpty }
    }
    t.question = list().joined(separator: "\n")
    _ = list()
    t.hints = list() + list()
    let n = d.u8(p); p += 1
    for _ in 0..<n where p < d.count {
        var s = Training.Solution()
        if kind == 1 {
            s.move = Move(d.u8(p) & 63, d.u8(p + 1) & 63, promo: (2...5).contains(d.u8(p + 2)) ? d.u8(p + 2) : 0)
            s.points = d.u8(p + 3); p += 4
        } else { s.points = d.u8(p); p += 1; s.text = list().first ?? "" }
        s.feedback = list().joined(separator: "\n")
        t.solutions.append(s)
    }
    return t.solutions.isEmpty ? nil : t
}
