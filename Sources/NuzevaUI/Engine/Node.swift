import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaLink

/// One Nuzeva at a time may own this Mac's data: the app or the headless service.
public final class NodeLock {
    private var fd: Int32 = -1; let file: URL
    public struct Owner: Codable { public var pid: Int32, kind: String, port: UInt16, since: Date }
    public init(_ p: AppPaths) { file = p.file("node.lock") }
    public func take(_ kind: String) -> Bool { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); let f = Darwin.open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600); guard f >= 0 else { return false }; guard flock(f, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(f); return false }; fd = f; note(kind, port: 0); return true }
    public func note(_ kind: String, port: UInt16) { guard fd >= 0, let d = try? Coding.encoder.encode(Owner(pid: getpid(), kind: kind, port: port, since: Date())) else { return }; ftruncate(fd, 0); lseek(fd, 0, SEEK_SET); _ = d.withUnsafeBytes { write(fd, $0.baseAddress, d.count) } }
    public func free() { if fd >= 0 { ftruncate(fd, 0); Darwin.close(fd); fd = -1 } }
    /// Who holds it now, or nil when nothing runs.
    public static func owner(_ p: AppPaths) -> Owner? { let u = p.file("node.lock"), f = Darwin.open(u.path, O_RDONLY | O_CLOEXEC); guard f >= 0 else { return nil }; defer { Darwin.close(f) }; if flock(f, LOCK_SH | LOCK_NB) == 0 { flock(f, LOCK_UN); return nil }; return (try? Data(contentsOf: u)).flatMap { try? Coding.decoder.decode(Owner.self, from: $0) } ?? Owner(pid: 0, kind: "unknown", port: 0, since: Date()) }
}

/// Optional start at login for a headless Primary. A per-user LaunchAgent, so no administrator password.
public enum LoginAgent {
    public static let label = "com.nuzeva.primary"
    public static func file(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL { home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    @discardableResult static func ctl(_ a: [String]) -> (Int32, String) { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = a; p.standardOutput = o; p.standardError = o; do { try p.run() } catch { return (-1, "\(error)") }; let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return (p.terminationStatus, String(decoding: d, as: UTF8.self)) }
    static var domains: [String] { ["gui/\(getuid())", "user/\(getuid())"] }
    public static var isLoaded: Bool { domains.contains { ctl(["print", "\($0)/\(label)"]).0 == 0 } }
    public static func plist(program: String, args: [String], log: String, env: [String: String]) -> [String: Any] { var d: [String: Any] = ["Label": label, "ProgramArguments": [program, "serve"] + args, "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ProcessType": "Background", "StandardOutPath": log, "StandardErrorPath": log, "LimitLoadToSessionType": ["Aqua", "Background"], "ThrottleInterval": 10]; if !env.isEmpty { d["EnvironmentVariables"] = env }; return d }
    public static func install(program: String, args: [String], paths: AppPaths) throws {
        let f = file(); try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        let env = ProcessInfo.processInfo.environment["NUZEVA_HOME"].map { ["NUZEVA_HOME": $0] } ?? [:]
        try PropertyListSerialization.data(fromPropertyList: plist(program: program, args: args, log: paths.file("primary.log").path, env: env), format: .xml, options: 0).write(to: f)
        for d in domains { ctl(["bootout", "\(d)/\(label)"]) }
        var why = ""; for d in domains { let r = ctl(["bootstrap", d, f.path]); if r.0 == 0 { return }; why = r.1 }
        try? FileManager.default.removeItem(at: f); throw NuzevaError("macOS did not accept the login item. \(why.trimmed)")
    }
    public static func remove() { for d in domains { ctl(["bootout", "\(d)/\(label)"]) }; try? FileManager.default.removeItem(at: file()) }
}

/// Copies this app to another Mac over SSH with keys the user already has. No password is asked for or stored.
public enum RemoteInstall {
    public static func bundle() -> URL? { let b = Bundle.main.bundleURL; return b.pathExtension == "app" ? b : nil }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    public static func valid(_ host: String) -> Bool { host.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.@:%-]*$"#, options: .regularExpression) != nil }
    static func options(_ port: Int?, _ extra: [String]) -> [String] { ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10"] + (port.map { ["-p", String($0)] } ?? []) + extra }
    /// Runs one command on the other Mac and returns what it printed.
    public static func run(_ host: String, port: Int? = nil, extra: [String] = [], _ cmd: String, input: Process? = nil) throws -> String {
        guard valid(host) else { throw NuzevaError("Write the other Mac as name@host.") }
        let p = Process(), o = Pipe(), er = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh"); p.arguments = options(port, extra) + [host, cmd]; p.standardOutput = o; p.standardError = er
        if let input { let i = Pipe(); input.standardOutput = i; p.standardInput = i } else { p.standardInput = FileHandle.nullDevice }
        try p.run(); try input?.run(); let q = DispatchQueue(label: "ssh.err"); var e = Data(); q.async { e = er.fileHandleForReading.readDataToEndOfFile() }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); q.sync {}
        guard p.terminationStatus == 0 else { let t = String(decoding: e, as: UTF8.self).trimmed; throw NuzevaError(t.contains("Permission denied") ? "The other Mac did not accept your SSH key. Add your key there first; Nuzeva never asks for a password." : "SSH to \(host) failed: \(t.clipped(300))") }
        return String(decoding: d, as: UTF8.self)
    }
    public static func install(_ host: String, port: Int? = nil, extra: [String] = [], app: URL, serve: Bool, login: Bool, name: String? = nil, env: [String: String] = [:], step: (String) -> Void) throws -> String {
        step("Checking \(host)"); let arch = try run(host, port: port, extra: extra, "uname -sm; sw_vers -productVersion").split(separator: "\n").map(String.init)
        guard arch.first == "Darwin arm64" else { throw NuzevaError("\(host) is not an Apple Silicon Mac.") }
        guard let v = arch.dropFirst().first?.split(separator: ".").first.flatMap({ Int($0) }), v >= 15 else { throw NuzevaError("\(host) needs macOS 15 or later.") }
        step("Copying the app"); let tar = Process(); tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); tar.arguments = ["-C", app.deletingLastPathComponent().path, "-czf", "-", app.lastPathComponent]; tar.standardError = FileHandle.nullDevice; tar.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE": "1"]) { $1 }
        let n = quote(app.lastPathComponent), e = env.map { "\($0.key)=\(quote($0.value))" }.joined(separator: " ")
        _ = try run(host, port: port, extra: extra, "set -e; mkdir -p ~/Applications; T=$(mktemp -d ~/Applications/.nuzeva-new.XXXXXX); trap 'rm -rf \"$T\"' EXIT; tar -xzf - -C \"$T\"; /usr/bin/codesign --verify --deep --strict \"$T\"/\(n); if [ -e ~/Applications/\(n) ]; then mv ~/Applications/\(n) \"$T/old\"; fi; mv \"$T\"/\(n) ~/Applications/\(n); rm -rf \"$T\"", input: tar)
        let cli = "\(e.isEmpty ? "" : "env \(e) ")~/Applications/\(n)/Contents/Helpers/nuzeva"
        guard serve else { return "Installed in ~/Applications on \(host). Open it there, or run: \(cli) serve" }
        step("Starting the Primary"); return try run(host, port: port, extra: extra, "\(cli) start\(login ? " --login" : "")\(name.map { " --name \(quote($0))" } ?? "")")
    }
}
