import Foundation
import NuzevaCore
import NuzevaStore
import NuzevaLink
import NuzevaAdopt

/// The same binary works in a terminal: serve, start, stop, pair, status, install and push.
public enum CLI {
    public static let verbs: Set<String> = ["serve", "adopt", "join", "start", "stop", "pair", "status", "devices", "push", "login", "sync", "help", "version", "--help", "--version", "-h"]
    static let help = """
    Nuzeva \(Nuzeva.version)

      nuzeva serve [--port N] [--data FOLDER] [--name NAME]   Run as a headless Primary in this terminal
      nuzeva adopt [--vault F] [--nuzehub F] [--wiki F] [--data FOLDER] [--check]
                                                              Look at existing data, or adopt it. --check writes nothing
      nuzeva join ADDRESS --code N [--port N] [--data FOLDER] Link this Mac to a Primary as a client
      nuzeva start [--login] [same options]                   Run in the background; --login also starts it at login
      nuzeva stop                                             Stop the background Primary and its login item
      nuzeva pair [--new]                                     Show the 6-digit code, port, names and fingerprint
      nuzeva status                                           Show role, notes, linked Macs and the data folder
      nuzeva devices [--unlink ID]                            List or unlink Macs
      nuzeva push USER@HOST [--serve] [--login] [--ssh-port N] [--identity FILE]
                                                              Install on another Mac over SSH with your own key

    Nothing here needs sudo or a system password.
    """
    static func opt(_ a: [String], _ k: String) -> String? { a.firstIndex(of: k).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
    static func out(_ s: String) { print(s); fflush(stdout) }
    static func fail(_ s: String) -> Never { FileHandle.standardError.write(Data("nuzeva: \(s)\n".utf8)); exit(1) }

    public static func run(_ a: [String]) {
        let paths = AppPaths(), rest = Array(a.dropFirst())
        do {
            switch a[0] {
            case "serve": serve(paths, rest); dispatchMain()
            case "adopt": try adopt(paths, rest)
            case "join": join(paths, rest); dispatchMain()
            case "start": try start(paths, rest)
            case "stop": LoginAgent.remove(); if let o = NodeLock.owner(paths) { guard o.kind == "headless", o.pid > 0 else { fail("The Nuzeva app is open here. Quit it from its menu.") }; kill(o.pid, SIGTERM); for _ in 0..<50 where NodeLock.owner(paths) != nil { usleep(100_000) }; out("Stopped.") } else { out("Nothing was running.") }
            case "pair": try pair(paths, new: rest.contains("--new"))
            case "status": try status(paths)
            case "devices": try devices(paths, rest)
            case "push": try push(rest)
            case "login": if rest.first == "off" { LoginAgent.remove(); out("Login item removed.") } else { out(LoginAgent.isLoaded ? "Login item is on." : "Login item is off.") }
            case "version", "--version": out("Nuzeva \(Nuzeva.version) (\(Nuzeva.build))")
            default: out(help)
            }
            exit(0)
        } catch { fail(error.localizedDescription) }
    }

    static func serve(_ paths: AppPaths, _ a: [String]) {
        let lock = NodeLock(paths); guard lock.take("headless") else { fail("Nuzeva is already running on this Mac (\(NodeLock.owner(paths)?.kind ?? "unknown")). Only one at a time.") }
        let port = opt(a, "--port").flatMap(UInt16.init) ?? Nuzeva.port, name = opt(a, "--name")
        signal(SIGPIPE, SIG_IGN); signal(SIGHUP, SIG_IGN)
        Task { @MainActor in
            let e = Engine(paths: paths, headless: true, name: name); keep = (e, lock)
            for s in [SIGTERM, SIGINT] { signal(s, SIG_IGN); let src = DispatchSource.makeSignalSource(signal: s, queue: .main); src.setEventHandler { MainActor.assumeIsolated { e.stop(); lock.free(); exit(0) } }; src.resume(); sources.append(src) }
            do {
                if !e.hasStore {
                    let d = opt(a, "--data").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Nuzeva")
                    out("Starting fresh in \(d.path)"); try paths.ensure(); let s = try DataStore.create(paths: paths, dataFolder: d, device: e.macName); try await e.use(s, port: port)
                } else { try await e.open(port: port) }
                if e.link!.pairing.current() == nil, e.isPrimary { e.showCode() }
                lock.note("headless", port: e.link!.port); if e.isPrimary { try pair(paths, new: false) } else { try status(paths) }; if case .readOnly(let w) = e.storeState { out(w) }
            } catch { lock.free(); fail(error.localizedDescription) }
        }
    }
    static func folder(_ a: [String]) -> URL { opt(a, "--data").map(url) ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Nuzeva") }
    static func url(_ s: String) -> URL { URL(fileURLWithPath: (s as NSString).expandingTildeInPath) }
    static func adopt(_ paths: AppPaths, _ a: [String]) throws {
        guard !DataStore.exists(paths) || a.contains("--check") else { throw NuzevaError("Nuzeva is already set up on this Mac. Import a NuzeHub export in Settings.") }
        var s = a.contains("--vault") || a.contains("--nuzehub") || a.contains("--wiki") ? AdoptSources() : Adopter.suggest()
        if let v = opt(a, "--vault") { s.vault = url(v) }; if let h = opt(a, "--nuzehub") { s.nuzehub = url(h) }; if let w = opt(a, "--wiki") { s.wiki = url(w) }
        let r = Adopter.dryRun(s); for l in r.lines { out("\(l.state.padding(toLength: 9, withPad: " ", startingAt: 0)) \(l.title): \(l.detail)") }
        if a.contains("--check") { out("Nothing was written."); return }
        guard r.problems.isEmpty, r.lines.contains(where: { $0.state == "READY" && $0.title != "Notes needing a look" }) else { throw NuzevaError(r.problems.first ?? "There is nothing to adopt. Name a --vault or --nuzehub folder.") }
        let (st, done) = try Adopter.adopt(s, paths: paths, dataFolder: folder(a), device: opt(a, "--name") ?? MacInfo.current().name, expecting: r)
        out("Adopted. Data folder \(folder(a).path), vault \(st.vault.root.path), first snapshot \(done.snapshotID ?? "none").")
    }
    static func join(_ paths: AppPaths, _ a: [String]) {
        let lock = NodeLock(paths); guard lock.take("headless") else { fail("Quit Nuzeva on this Mac first.") }
        guard let host = a.first, !host.hasPrefix("-"), let code = opt(a, "--code") else { fail("Example: nuzeva join mac-mini.local --code 123456") }
        Task { @MainActor in
            let e = Engine(paths: paths, headless: true, name: opt(a, "--name")); keep = (e, lock)
            do {
                try paths.ensure()
                if !e.hasStore { try await e.use(try DataStore.create(paths: paths, dataFolder: folder(a), adoptVault: nil, device: e.macName, starter: false), port: 0, browse: false, loops: false) } else { try await e.open(port: 0, browse: false, loops: false) }
                try await e.join(nil, address: host, port: opt(a, "--port").flatMap(UInt16.init) ?? Nuzeva.port, code: code)
                for _ in 0..<600 { if e.sync.lastSync != nil, !e.sync.syncing { break }; try await Task.sleep(nanoseconds: 200_000_000); e.pullLink() }
                if e.sync.lastSync == nil { fail("Linked, but the first copy has not arrived yet: \(e.sync.error ?? "no answer"). It will continue when Nuzeva runs here.") }
                out("Linked to \(e.fleet?.primary?.info.name ?? host). Notes here: \((try? e.store?.vault.scan().count) ?? 0). Open Nuzeva to use it."); e.stop(); lock.free(); exit(0)
            } catch { lock.free(); fail(error.localizedDescription) }
        }
    }
    @MainActor static var keep: (Engine, NodeLock)?, sources: [DispatchSourceSignal] = []

    static func program() -> String { (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().path }
    static func start(_ paths: AppPaths, _ a: [String]) throws {
        if let o = NodeLock.owner(paths) { if o.kind != "headless" { throw NuzevaError("The Nuzeva app is open here. Quit it first.") }; out("Already running."); try shown(paths); return }
        try paths.ensure(); let args = a.filter { $0 != "--login" }
        if a.contains("--login") { try LoginAgent.install(program: program(), args: args, paths: paths) } else {
            let log = paths.file("primary.log"); FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]); let h = try FileHandle(forWritingTo: log), p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup"); p.arguments = [program(), "serve"] + args; p.standardInput = FileHandle.nullDevice; p.standardOutput = h; p.standardError = h; try p.run()
        }
        for _ in 0..<150 { if let o = NodeLock.owner(paths), o.port > 0, PairingDesk(paths).current() != nil || SafeFile.load(Fleet.self, from: paths.file("fleet.json")) != nil { try shown(paths); return }; usleep(100_000) }
        throw NuzevaError("It did not start. Look at \(paths.file("primary.log").path)")
    }
    /// A Primary shows its code; a client shows what it is linked to.
    static func shown(_ paths: AppPaths) throws { if let f = SafeFile.load(Fleet.self, from: paths.file("fleet.json")), let me = try? NodeIdentity.loadOrCreate(paths), f.primaryID != me.id { try status(paths) } else { try pair(paths, new: false) } }
    static func pair(_ paths: AppPaths, new: Bool) throws {
        guard DataStore.exists(paths) else { throw NuzevaError("Nuzeva is not set up on this Mac. Run: nuzeva serve") }
        let me = try NodeIdentity.loadOrCreate(paths), f = SafeFile.load(Fleet.self, from: paths.file("fleet.json")), o = NodeLock.owner(paths), desk = PairingDesk(paths)
        if let f, f.primaryID != me.id { throw NuzevaError("This Mac is a client of \(f.primary?.info.name ?? "another Mac"). Read the code on the Primary.") }
        let c = new ? desk.renew(ttl: nil) : desk.current() ?? desk.renew(ttl: nil)
        out("""

          Pairing code   \(c.digits.prefix(3)) \(c.digits.suffix(3))\(c.expires.map { "   (until \(Clock.format($0, "HH:mm:ss")))" } ?? "")
          Port           \(o?.port ?? Nuzeva.port)
          This Mac       \(Interfaces.reachableNames().prefix(6).joined(separator: "\n                 "))
          Fingerprint    \(NodeIdentity.pretty(me.fingerprint))
          Service        \(o == nil ? "not running; start it with: nuzeva start" : "running (\(o!.kind), process \(o!.pid))")

        On the other Mac: Nuzeva, Systems, Link this Mac to a Primary. A code works once.

        """)
    }
    static func status(_ paths: AppPaths) throws {
        guard DataStore.exists(paths) else { out("Not set up on this Mac."); return }
        let o = NodeLock.owner(paths), c = SafeFile.load(LocalConfig.self, from: DataStore.configFile(paths)), me = try NodeIdentity.loadOrCreate(paths), f = SafeFile.load(Fleet.self, from: paths.file("fleet.json")), v = c?.vault.resolve()
        let n = v.flatMap { FileManager.default.enumerator(at: $0, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) }?.reduce(0) { $0 + ((($1 as? URL)?.pathExtension.lowercased() == "md") ? 1 : 0) }
        out("Service      \(o.map { "\($0.kind), process \($0.pid), port \($0.port)" } ?? "not running")\nRole         \(f == nil || f!.primaryID == me.id ? "Primary" : "client of \(f!.primary?.info.name ?? "?")")\nData folder  \(c?.data.resolve()?.path ?? "away: \(c?.data.path ?? "?")")\nVault        \(v?.path ?? "away: \(c?.vault.path ?? "?")")\nNotes        \(n.map(String.init) ?? "unknown while the drive is away")\nAt login     \(LoginAgent.isLoaded ? "yes" : "no")\nMacs         \(f?.devices.count ?? 1)")
    }
    static func devices(_ paths: AppPaths, _ a: [String]) throws {
        guard let f = SafeFile.load(Fleet.self, from: paths.file("fleet.json")) else { out("No Macs are linked."); return }
        if opt(a, "--unlink") != nil { throw NuzevaError("Unlink a Mac in Systems on the Primary, or stop the headless Primary and open the app.") }
        for d in f.devices { out("\(d.id == f.primaryID ? "Primary" : "client ")  \(d.info.name)  \(d.info.chip), \(d.info.memoryGB) GB  last seen \(Clock.ago(d.lastSeen))  \(d.id)") }
    }
    static func push(_ a: [String]) throws {
        guard let h = a.first, !h.hasPrefix("-") else { throw NuzevaError("Which Mac? Example: nuzeva push you@mac-mini.local --serve") }
        guard let app = RemoteInstall.bundle() ?? { let u = URL(fileURLWithPath: program()).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent(); return u.pathExtension == "app" ? u : nil }() else { throw NuzevaError("Run this from the installed app.") }
        var x: [String] = []; if let i = opt(a, "--identity") { x += ["-i", (i as NSString).expandingTildeInPath, "-o", "IdentitiesOnly=yes"] }; if let k = opt(a, "--known-hosts") { x += ["-o", "UserKnownHostsFile=\(k)"] }
        out(try RemoteInstall.install(h, port: opt(a, "--ssh-port").flatMap(Int.init), extra: x, app: app, serve: a.contains("--serve"), login: a.contains("--login"), name: opt(a, "--name"), env: opt(a, "--home").map { ["NUZEVA_HOME": $0] } ?? [:]) { out("\($0)\u{2026}") })
    }
}
