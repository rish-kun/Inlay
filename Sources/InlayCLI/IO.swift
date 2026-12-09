// Small Darwin helpers: environment, cwd, whole-file reads and writes, folders, the executable's
// real path. Foundation-free, like the rest of the CLI.
#if canImport(Darwin)
import Darwin
import MachO   // _NSGetExecutablePath; part of libSystem, no extra library
#endif

enum IO {
    static func env(_ key: String) -> String? { getenv(key).map { String(cString: $0) } }

    static func cwd() -> String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        return buf.withUnsafeMutableBufferPointer { p -> String? in
            guard getcwd(p.baseAddress, p.count) != nil else { return nil }
            return String(cString: p.baseAddress!)
        }
    }

    static func errorText(_ e: Int32 = errno) -> String { String(cString: strerror(e)) }

    @discardableResult
    static func writeAll(_ fd: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let n = Darwin.write(fd, bytes.baseAddress! + offset, bytes.count - offset)
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += n
        }
        return true
    }

    @discardableResult
    static func write(_ fd: Int32, _ text: String) -> Bool {
        var s = text
        return s.withUTF8 { writeAll(fd, UnsafeRawBufferPointer($0)) }
    }

    @discardableResult
    static func write(_ fd: Int32, bytes: [UInt8]) -> Bool {
        bytes.withUnsafeBytes { writeAll(fd, $0) }
    }

    /// Everything readable from `fd` until EOF.
    static func readAll(_ fd: Int32) -> [UInt8]? {
        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { return out }
            out.append(contentsOf: chunk[0..<n])
        }
    }

    static func readFile(_ path: String) -> [UInt8]? {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        return readAll(fd)
    }

    /// Writes `bytes` to `path` (replacing it). Returns errno on failure.
    static func writeFile(_ path: String, _ bytes: [UInt8], mode: mode_t = 0o644) -> Int32? {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode)
        guard fd >= 0 else { return errno }
        defer { close(fd) }
        return write(fd, bytes: bytes) ? nil : errno
    }

    /// `mkdir -p`. Returns errno on failure.
    static func makeDirectories(_ path: String, mode: mode_t = 0o755) -> Int32? {
        var built = ""
        for comp in path.split(separator: "/") {
            built += "/" + comp
            if mkdir(built, mode) != 0, errno != EEXIST { return errno }
        }
        var st = stat()
        guard stat(path, &st) == 0 else { return errno }
        return (st.st_mode & S_IFMT) == S_IFDIR ? nil : ENOTDIR
    }

    static func lstatMode(_ path: String) -> mode_t? {
        var st = stat()
        return lstat(path, &st) == 0 ? st.st_mode & S_IFMT : nil
    }

    static func readLink(_ path: String) -> String? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let n = readlink(path, &buf, buf.count - 1)
        guard n >= 0 else { return nil }
        return String(decoding: buf[0..<n].map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    /// This binary's path with symlinks resolved (`…/Inlay.app/Contents/Helpers/inlay` when
    /// installed, even when run through `~/.local/bin/inlay`).
    static func executablePath() -> String? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buf = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buf, &size) == 0 else { return nil }
        let raw = buf.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        return realPath(raw) ?? raw
    }

    static func dirname(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    /// Monotonic milliseconds.
    static func nowMs() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000 }
}
