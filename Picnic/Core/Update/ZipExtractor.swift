import Compression
import Foundation

/// One entry from a ZIP central directory.
struct ZipEntry {
    let path: String
    let method: UInt16
    let flags: UInt16
    let crc32: UInt32
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let localHeaderOffset: UInt64
    let externalAttributes: UInt32
    /// Upper byte of "version made by": 3 = Unix, 0 = MS-DOS.
    let hostSystem: UInt8

    var isDirectory: Bool { path.hasSuffix("/") }
    private var unixMode: UInt32 { (externalAttributes >> 16) & 0xFFFF }
    var isSymlink: Bool { hostSystem == 3 && (unixMode & 0o170000) == 0o120000 }
    var isExecutable: Bool { hostSystem == 3 && (unixMode & 0o111) != 0 }
}

/// A minimal, dependency-free ZIP reader: central directory (with ZIP64), stored and deflated entries,
/// CRC-32 checks and chunked IO so memory stays flat. Deflate goes through Apple's Compression framework
/// (`COMPRESSION_ZLIB` is raw DEFLATE without a zlib header, which is exactly what ZIP stores).
final class ZipArchive {
    let entries: [ZipEntry]
    private let handle: FileHandle

    private static let chunkSize = 256 * 1024
    private static let outputSize = 1024 * 1024

    init(url: URL) throws {
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw UpdateError.unzip("Couldn't open the IPA: \(error.localizedDescription)")
        }
        do {
            entries = try Self.readCentralDirectory(handle)
        } catch {
            try? handle.close()
            throw error
        }
    }

    deinit {
        try? handle.close()
    }

    // MARK: Central directory

    private static func readCentralDirectory(_ handle: FileHandle) throws -> [ZipEntry] {
        let fileSize: UInt64
        do {
            fileSize = try handle.seekToEnd()
        } catch {
            throw UpdateError.unzip("Couldn't read the IPA size: \(error.localizedDescription)")
        }
        guard fileSize >= 22 else { throw UpdateError.unzip("The file is too small to be a ZIP archive.") }

        // End of central directory: the last 22 bytes plus a comment of up to 64 KB.
        let tailLength = Int(min(fileSize, 22 + 0xFFFF))
        let tailStart = fileSize - UInt64(tailLength)
        let tail = ByteReader(try read(handle, at: tailStart, count: tailLength))
        var eocd = -1
        var index = tailLength - 22
        while index >= 0 {
            if tail.bytes[index] == 0x50, tail.bytes[index + 1] == 0x4B, tail.bytes[index + 2] == 0x05, tail.bytes[index + 3] == 0x06 {
                eocd = index
                break
            }
            index -= 1
        }
        guard eocd >= 0 else { throw UpdateError.unzip("No end-of-central-directory record; the IPA is truncated or not a ZIP.") }

        var entryCount = UInt64(try tail.u16(eocd + 10))
        var directorySize = UInt64(try tail.u32(eocd + 12))
        var directoryOffset = UInt64(try tail.u32(eocd + 16))

        if entryCount == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            // ZIP64: the locator sits right before the classic record.
            let locator = eocd - 20
            guard locator >= 0, try tail.u32(locator) == 0x0706_4B50 else {
                throw UpdateError.unzip("ZIP64 archive without a ZIP64 locator.")
            }
            let recordOffset = try tail.u64(locator + 8)
            guard recordOffset + 56 <= fileSize else { throw UpdateError.unzip("Bad ZIP64 record offset.") }
            let record = ByteReader(try read(handle, at: recordOffset, count: 56))
            guard try record.u32(0) == 0x0606_4B50 else { throw UpdateError.unzip("Bad ZIP64 end-of-central-directory record.") }
            entryCount = try record.u64(32)
            directorySize = try record.u64(40)
            directoryOffset = try record.u64(48)
        }

        guard entryCount > 0, entryCount < 500_000 else { throw UpdateError.unzip("Unexpected entry count \(entryCount).") }
        guard directorySize < 256 * 1024 * 1024, directoryOffset + directorySize <= fileSize else {
            throw UpdateError.unzip("The central directory is out of bounds.")
        }

        let directory = ByteReader(try read(handle, at: directoryOffset, count: Int(directorySize)))
        var entries: [ZipEntry] = []
        entries.reserveCapacity(Int(entryCount))
        var position = 0
        for _ in 0..<entryCount {
            guard try directory.u32(position) == 0x0201_4B50 else {
                throw UpdateError.unzip("Corrupt central directory at entry \(entries.count).")
            }
            let madeBy = try directory.u16(position + 4)
            let flags = try directory.u16(position + 8)
            let method = try directory.u16(position + 10)
            let crc = try directory.u32(position + 16)
            var compressed = UInt64(try directory.u32(position + 20))
            var uncompressed = UInt64(try directory.u32(position + 24))
            let nameLength = Int(try directory.u16(position + 28))
            let extraLength = Int(try directory.u16(position + 30))
            let commentLength = Int(try directory.u16(position + 32))
            let external = try directory.u32(position + 38)
            var offset = UInt64(try directory.u32(position + 42))
            let nameStart = position + 46
            let next = nameStart + nameLength + extraLength + commentLength
            guard next <= directory.bytes.count else { throw UpdateError.unzip("Central directory entry runs past the end.") }
            let name = String(decoding: directory.bytes[nameStart..<(nameStart + nameLength)], as: UTF8.self)

            if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || offset == 0xFFFF_FFFF {
                var extra = nameStart + nameLength
                let extraEnd = extra + extraLength
                while extra + 4 <= extraEnd {
                    let tag = try directory.u16(extra)
                    let size = Int(try directory.u16(extra + 2))
                    if tag == 0x0001 {
                        var field = extra + 4
                        if uncompressed == 0xFFFF_FFFF { uncompressed = try directory.u64(field); field += 8 }
                        if compressed == 0xFFFF_FFFF { compressed = try directory.u64(field); field += 8 }
                        if offset == 0xFFFF_FFFF { offset = try directory.u64(field); field += 8 }
                        break
                    }
                    extra += 4 + size
                }
            }

            entries.append(ZipEntry(
                path: name,
                method: method,
                flags: flags,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: offset,
                externalAttributes: external,
                hostSystem: UInt8(truncatingIfNeeded: madeBy >> 8)
            ))
            position = next
        }
        return entries
    }

    // MARK: Entry data

    /// Streams the entry's decoded bytes into `sink`, verifying size and CRC-32.
    func decode(_ entry: ZipEntry, into sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        if entry.flags & 0x0001 != 0 {
            throw UpdateError.unzip("\(entry.path) is encrypted.")
        }
        let header = ByteReader(try Self.read(handle, at: entry.localHeaderOffset, count: 30))
        guard try header.u32(0) == 0x0403_4B50 else { throw UpdateError.unzip("Bad local header for \(entry.path).") }
        let dataOffset = entry.localHeaderOffset + 30 + UInt64(try header.u16(26)) + UInt64(try header.u16(28))
        do {
            try handle.seek(toOffset: dataOffset)
        } catch {
            throw UpdateError.unzip("Couldn't seek to \(entry.path): \(error.localizedDescription)")
        }

        var crc: UInt32 = 0
        var written: UInt64 = 0
        try withoutActuallyEscaping(sink) { escapableSink in
            let counting: (UnsafeRawBufferPointer) throws -> Void = { buffer in
                written += UInt64(buffer.count)
                guard written <= entry.uncompressedSize else {
                    throw UpdateError.unzip("\(entry.path) is larger than its header says.")
                }
                crc = CRC32.update(crc, buffer)
                try escapableSink(buffer)
            }
            switch entry.method {
            case 0:
                try copyStored(entry, into: counting)
            case 8:
                try inflate(entry, into: counting)
            default:
                throw UpdateError.unzip("\(entry.path) uses unsupported compression method \(entry.method).")
            }
        }

        guard written == entry.uncompressedSize else {
            throw UpdateError.unzip("\(entry.path) is \(written) bytes, expected \(entry.uncompressedSize).")
        }
        guard crc == entry.crc32 else {
            throw UpdateError.unzip("CRC-32 mismatch for \(entry.path).")
        }
    }

    private func copyStored(_ entry: ZipEntry, into sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        var remaining = entry.compressedSize
        while remaining > 0 {
            let wanted = Int(min(UInt64(Self.outputSize), remaining))
            try autoreleasepool {
                let chunk = try readChunk(wanted, entry: entry)
                try chunk.withUnsafeBytes { try sink($0) }
                remaining -= UInt64(chunk.count)
            }
        }
    }

    private func inflate(_ entry: ZipEntry, into sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let input = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkSize)
        defer { input.deallocate() }
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.outputSize)
        defer { output.deallocate() }
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }

        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw UpdateError.unzip("Couldn't start the DEFLATE decoder.")
        }
        defer { compression_stream_destroy(stream) }

        stream.pointee.src_ptr = UnsafePointer(input)
        stream.pointee.src_size = 0
        var remaining = entry.compressedSize
        var stalls = 0

        while true {
            if stream.pointee.src_size == 0, remaining > 0 {
                let wanted = Int(min(UInt64(Self.chunkSize), remaining))
                let count: Int = try autoreleasepool {
                    let chunk = try readChunk(wanted, entry: entry)
                    chunk.copyBytes(to: input, count: chunk.count)
                    return chunk.count
                }
                stream.pointee.src_ptr = UnsafePointer(input)
                stream.pointee.src_size = count
                remaining -= UInt64(count)
            }

            stream.pointee.dst_ptr = output
            stream.pointee.dst_size = Self.outputSize
            let sourceBefore = stream.pointee.src_size
            let flags: Int32 = remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(stream, flags)
            let produced = Self.outputSize - stream.pointee.dst_size
            if produced > 0 {
                try sink(UnsafeRawBufferPointer(start: UnsafeRawPointer(output), count: produced))
            }

            if status == COMPRESSION_STATUS_END {
                break
            }
            if status != COMPRESSION_STATUS_OK {
                throw UpdateError.unzip("Corrupt DEFLATE data in \(entry.path).")
            }
            if produced == 0, stream.pointee.src_size == sourceBefore {
                stalls += 1
                if stalls > 2 {
                    throw UpdateError.unzip("DEFLATE data for \(entry.path) ended early.")
                }
            } else {
                stalls = 0
            }
        }
    }

    private func readChunk(_ count: Int, entry: ZipEntry) throws -> Data {
        let chunk: Data
        do {
            chunk = try handle.read(upToCount: count) ?? Data()
        } catch {
            throw UpdateError.unzip("Reading \(entry.path) failed: \(error.localizedDescription)")
        }
        guard !chunk.isEmpty else { throw UpdateError.unzip("\(entry.path) is truncated.") }
        return chunk
    }

    private static func read(_ handle: FileHandle, at offset: UInt64, count: Int) throws -> [UInt8] {
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: count) ?? Data()
            guard data.count == count else { throw UpdateError.unzip("Unexpected end of file.") }
            return [UInt8](data)
        } catch let error as UpdateError {
            throw error
        } catch {
            throw UpdateError.unzip("Read failed: \(error.localizedDescription)")
        }
    }
}

/// Bounds-checked little-endian reads.
private struct ByteReader {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    private func check(_ offset: Int, _ length: Int) throws {
        guard offset >= 0, offset + length <= bytes.count else {
            throw UpdateError.unzip("Unexpected end of ZIP structure.")
        }
    }

    func u16(_ offset: Int) throws -> UInt16 {
        try check(offset, 2)
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    func u32(_ offset: Int) throws -> UInt32 {
        try check(offset, 4)
        var value: UInt32 = 0
        for index in 0..<4 {
            value |= UInt32(bytes[offset + index]) << (8 * UInt32(index))
        }
        return value
    }

    func u64(_ offset: Int) throws -> UInt64 {
        try check(offset, 8)
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(bytes[offset + index]) << (8 * UInt64(index))
        }
        return value
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    static func update(_ crc: UInt32, _ buffer: UnsafeRawBufferPointer) -> UInt32 {
        var value = ~crc
        table.withUnsafeBufferPointer { table in
            for byte in buffer {
                value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
            }
        }
        return ~value
    }
}

/// Extracts `Payload/<Name>.app` from an IPA.
enum IPAExtractor {
    /// Unpacks every `Payload/` entry into `destination` and returns the URL of the single `.app` inside.
    static func extractApp(from ipa: URL, to destination: URL, log: UpdateLog, progress: ((Double) -> Void)? = nil) throws -> URL {
        let archive = try ZipArchive(url: ipa)
        let fileManager = FileManager.default

        var appNames = Set<String>()
        var payloadEntries: [(entry: ZipEntry, relative: String)] = []
        for entry in archive.entries {
            guard let relative = safeRelativePath(entry.path) else {
                throw UpdateError.unzip("Refusing unsafe path \"\(entry.path)\".")
            }
            let components = relative.split(separator: "/")
            guard components.count >= 2, components[0] == "Payload" else { continue }
            let appName = String(components[1])
            guard appName.hasSuffix(".app") else { continue }
            appNames.insert(appName)
            payloadEntries.append((entry, relative))
        }
        guard appNames.count == 1, let appName = appNames.first else {
            throw UpdateError.unzip(appNames.isEmpty ? "No Payload/*.app in the IPA." : "More than one app in Payload/: \(appNames.sorted().joined(separator: ", ")).")
        }
        log.add("ZIP: \(archive.entries.count) entries, \(payloadEntries.count) in Payload/\(appName)")

        let totalBytes = max(payloadEntries.reduce(UInt64(0)) { $0 + $1.entry.uncompressedSize }, 1)
        var doneBytes: UInt64 = 0
        var executables = 0
        var symlinks = 0

        for (entry, relative) in payloadEntries {
            let target = destination.appendingPathComponent(relative, isDirectory: entry.isDirectory)
            do {
                if entry.isDirectory {
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: NSNumber(value: 0o755)])
                    continue
                }
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.removeItem(at: target)
                }

                if entry.isSymlink {
                    var linkData = Data()
                    try archive.decode(entry) { linkData.append(contentsOf: $0) }
                    let linkTarget = String(decoding: linkData, as: UTF8.self)
                    guard !linkTarget.hasPrefix("/") else {
                        throw UpdateError.unzip("Refusing absolute symlink \(relative) → \(linkTarget).")
                    }
                    try fileManager.createSymbolicLink(atPath: target.path, withDestinationPath: linkTarget)
                    symlinks += 1
                } else {
                    guard fileManager.createFile(atPath: target.path, contents: nil) else {
                        throw UpdateError.permissions("Couldn't create \(relative).")
                    }
                    let output = try FileHandle(forWritingTo: target)
                    defer { try? output.close() }
                    try archive.decode(entry) { buffer in
                        guard let base = buffer.baseAddress, buffer.count > 0 else { return }
                        try output.write(contentsOf: Data(bytes: base, count: buffer.count))
                    }
                    let mode: Int = entry.isExecutable ? 0o755 : 0o644
                    if entry.isExecutable { executables += 1 }
                    try fileManager.setAttributes([.posixPermissions: NSNumber(value: mode)], ofItemAtPath: target.path)
                }
            } catch let error as UpdateError {
                throw error
            } catch {
                throw UpdateError.unzip("Writing \(relative) failed: \(error.localizedDescription)")
            }
            doneBytes += entry.uncompressedSize
            progress?(Double(doneBytes) / Double(totalBytes))
        }

        log.add("Unpacked \(ByteCountFormatter.string(fromByteCount: Int64(clamping: doneBytes), countStyle: .file)), \(executables) executable file(s), \(symlinks) symlink(s)")
        return destination.appendingPathComponent("Payload", isDirectory: true).appendingPathComponent(appName, isDirectory: true)
    }

    /// Rejects absolute paths and `..` so entries can't escape the destination.
    static func safeRelativePath(_ path: String) -> String? {
        guard !path.hasPrefix("/"), !path.contains("\\") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains(where: { $0 == ".." }) else { return nil }
        let cleaned = components.filter { $0 != "." }.joined(separator: "/")
        if path.hasSuffix("/") && !cleaned.isEmpty { return cleaned + "/" }
        return cleaned
    }
}
