import Foundation
import Compression
import NuzevaCore

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func update(_ crc: UInt32, _ data: Data) -> UInt32 { var c = ~crc; data.withUnsafeBytes { b in for x in b { c = table[Int((c ^ UInt32(x)) & 0xFF)] ^ (c >> 8) } }; return ~c }
}

private extension Data {
    mutating func put16(_ v: Int) { var x = UInt16(truncatingIfNeeded: v).littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func put32(_ v: UInt32) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    func u16(_ i: Int) -> Int { Int(self[startIndex + i]) | Int(self[startIndex + i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
}

/// Writes a plain ZIP file: UTF-8 names, no user or group ids, no dates, no extra fields, so nothing about the Mac gets in.
final class ZipWriter {
    private let out: FileHandle
    private var central = Data(), offset: UInt64 = 0, count = 0
    init(_ url: URL) throws { guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw NuzevaError("The bundle could not be written there.") }; out = try FileHandle(forWritingTo: url) }

    func add(_ name: String, file: URL) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        if size <= 32 << 20 { try add(name, data: try Data(contentsOf: file)); return }
        // Large files are stored as they are and never held in memory whole.
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        var crc: UInt32 = 0, n: Int64 = 0
        while let c = try h.read(upToCount: 1 << 20), !c.isEmpty { crc = CRC32.update(crc, c); n += Int64(c.count) }
        try head(name, method: 0, crc: crc, packed: n, size: n); try h.seek(toOffset: 0)
        var again: Int64 = 0
        while let c = try h.read(upToCount: 1 << 20), !c.isEmpty { try write(c); again += Int64(c.count) }
        guard again == n else { throw NuzevaError("\((name as NSString).lastPathComponent) changed while it was being exported. Try again.") }
    }
    func add(_ name: String, data: Data) throws {
        let crc = CRC32.update(0, data)
        if data.count > 64, let z = try? (data as NSData).compressed(using: .zlib) as Data, z.count < data.count { try head(name, method: 8, crc: crc, packed: Int64(z.count), size: Int64(data.count)); try write(z) }
        else { try head(name, method: 0, crc: crc, packed: Int64(data.count), size: Int64(data.count)); try write(data) }
    }
    private func write(_ d: Data) throws { try out.write(contentsOf: d); offset += UInt64(d.count) }
    private func head(_ name: String, method: Int, crc: UInt32, packed: Int64, size: Int64) throws {
        guard count < 65_000, offset + UInt64(packed) < 0xF000_0000, size < 0xF000_0000 else { throw NuzevaError("This is too much for one bundle. Leave out attachments and try again.") }
        let n = Data(name.utf8); var h = Data()
        h.put16(20); h.put16(0x0800); h.put16(method); h.put16(0); h.put16(0x21); h.put32(crc); h.put32(UInt32(packed)); h.put32(UInt32(size)); h.put16(n.count); h.put16(0)
        central.put32(0x0201_4B50); central.put16(0x0314); central.append(h); central.put16(0); central.put16(0); central.put16(0); central.put32(0o100644 << 16); central.put32(UInt32(offset)); central.append(n)
        var l = Data(); l.put32(0x0403_4B50); l.append(h); l.append(n); try write(l); count += 1
    }
    func finish() throws {
        let at = offset, size = central.count; try write(central)
        var e = Data(); e.put32(0x0605_4B50); e.put16(0); e.put16(0); e.put16(count); e.put16(count); e.put32(UInt32(size)); e.put32(UInt32(at)); e.put16(0)
        try write(e); try out.synchronize(); try out.close()
    }
}

/// What a bundle may contain. Tests use smaller numbers.
public struct BundleLimits: Sendable {
    public var totalBytes: Int64 = 4_000_000_000, entries = 65_000, packedEntry: Int64 = 256_000_000, manifestBytes: Int64 = 64_000_000
    public init() {}
}

/// Reads a ZIP file without trusting it: names, sizes, links and overlaps are checked before a byte is unpacked.
final class ZipReader {
    struct Entry { var name: String, method: Int, crc: UInt32, packed: Int64, size: Int64, at: UInt64 }
    static let notBundle = NuzevaError("This file is not a Nuzeva bundle."), damaged = NuzevaError("This bundle is damaged or was changed. Nothing was imported.")
    static let unsafe = NuzevaError("This bundle contains a file name or link that is not allowed. Nothing was imported."), tooBig = NuzevaError("This bundle is too large to import safely. Nothing was imported.")
    private let file: FileHandle
    private(set) var entries: [Entry] = []

    init(_ url: URL, limits: BundleLimits) throws {
        guard let f = try? FileHandle(forReadingFrom: url), let len = try? f.seekToEnd() else { throw Self.notBundle }
        file = f
        guard len >= 22, let first = try? read(0, 4), first.u32(0) == 0x0403_4B50 else { throw Self.notBundle }
        let tail = Int(min(len, 65_557)), t = try read(len - UInt64(tail), tail)
        guard let e = stride(from: tail - 22, through: 0, by: -1).first(where: { t.u32($0) == 0x0605_4B50 && $0 + 22 + t.u16($0 + 20) == tail }) else { throw Self.damaged }
        let count = t.u16(e + 10), size = Int(t.u32(e + 12)), start = UInt64(t.u32(e + 16)), eocd = len - UInt64(tail) + UInt64(e)
        guard t.u16(e + 4) == 0, t.u16(e + 6) == 0, t.u16(e + 8) == count, count != 0xFFFF, start + UInt64(size) == eocd else { throw Self.damaged }
        guard count <= limits.entries, size <= 200_000_000 else { throw Self.tooBig }
        let c = try read(start, size); var p = 0, seen: Set<String> = [], total: Int64 = 0
        for _ in 0..<count {
            guard p + 46 <= c.count, c.u32(p) == 0x0201_4B50 else { throw Self.damaged }
            let flags = c.u16(p + 8), method = c.u16(p + 10), n = c.u16(p + 28), x = c.u16(p + 30), k = c.u16(p + 32), mode = c.u32(p + 38) >> 16
            let entry = (crc: c.u32(p + 16), packed: Int64(c.u32(p + 20)), size: Int64(c.u32(p + 24)), at: UInt64(c.u32(p + 42)))
            guard p + 46 + n + x + k <= c.count, let name = String(data: c.subdata(in: c.startIndex + p + 46 ..< c.startIndex + p + 46 + n), encoding: .utf8) else { throw Self.damaged }
            p += 46 + n + x + k
            // Only ordinary files. A symbolic link, device or folder entry has no business in a bundle.
            guard mode & 0xF000 == 0 || mode & 0xF000 == 0x8000, Self.safe(name) else { throw Self.unsafe }
            guard seen.insert(name.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw Self.unsafe }
            guard flags & 1 == 0, method == 0 && entry.packed == entry.size || method == 8 else { throw Self.damaged }
            total += entry.size
            guard total <= limits.totalBytes, method == 0 || entry.size <= limits.packedEntry, method == 0 || entry.size <= 4096 + entry.packed * 1100 else { throw Self.tooBig }
            entries.append(Entry(name: name, method: method, crc: entry.crc, packed: entry.packed, size: entry.size, at: entry.at))
        }
        guard p == c.count else { throw Self.damaged }
        // Two entries that share bytes are a known way to make a small file unpack into a huge one.
        var end: UInt64 = 0
        for e in entries.sorted(by: { $0.at < $1.at }) { guard e.at >= end, e.at + 30 + UInt64(e.name.utf8.count) + UInt64(e.packed) <= start else { throw Self.damaged }; end = e.at + 30 + UInt64(e.name.utf8.count) + UInt64(e.packed) }
    }
    deinit { try? file.close() }

    static func safe(_ n: String) -> Bool {
        guard !n.isEmpty, n.utf8.count < 1100, !n.hasPrefix("/"), !n.hasPrefix("~"), !n.contains("\\"), !n.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return n.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }
    private func read(_ at: UInt64, _ n: Int) throws -> Data {
        if n == 0 { return Data() }
        do { try file.seek(toOffset: at); guard let d = try file.read(upToCount: n), d.count == n else { throw Self.damaged }; return d } catch { throw Self.damaged }
    }
    private func start(_ e: Entry) throws -> UInt64 {
        let h = try read(e.at, 30), n = h.u16(26)
        guard h.u32(0) == 0x0403_4B50, h.u16(8) == e.method, try read(e.at + 30, n) == Data(e.name.utf8) else { throw Self.damaged }
        return e.at + 30 + UInt64(n) + UInt64(h.u16(28))
    }
    func data(_ e: Entry) throws -> Data {
        let raw = try read(try start(e), Int(e.packed)); var out = raw
        if e.method == 8 {
            // Never unpacks more than the size the bundle states.
            let cap = Int(e.size) + 1; out = Data(count: cap)
            let n = out.withUnsafeMutableBytes { o in raw.withUnsafeBytes { i in i.count == 0 ? 0 : compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, cap, i.bindMemory(to: UInt8.self).baseAddress!, i.count, nil, COMPRESSION_ZLIB) } }
            guard n == Int(e.size) else { throw Self.damaged }; out = out.prefix(n)
        }
        guard CRC32.update(0, out) == e.crc else { throw Self.damaged }
        return Data(out)
    }
    /// Unpacks one entry and returns its SHA-256.
    func extract(_ e: Entry, to url: URL) throws -> String {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if e.method == 8 || e.size <= 32 << 20 { let d = try data(e); try d.write(to: url); return Hash.sha256(d) }
        var at = try start(e), left = e.size, crc: UInt32 = 0
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw NuzevaError("There is not enough room for this import and its backup.") }
        let o = try FileHandle(forWritingTo: url); defer { try? o.close() }
        while left > 0 { let c = try read(at, Int(min(left, 1 << 20))); try o.write(contentsOf: c); crc = CRC32.update(crc, c); at += UInt64(c.count); left -= Int64(c.count) }
        guard crc == e.crc else { throw Self.damaged }
        return try Hash.file(url)
    }
}
