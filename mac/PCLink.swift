import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct Drive: Decodable { let name: String; let freeGB: Int }
struct Status: Decodable {
    let host: String, route: String, address: String
    let since: Double, now: Double, last: Double
    let busy: Bool
    let drives: [Drive]
}

/// The name of the PC in ~/.ssh/config. Change it with: defaults write local.pclink.mac host other-name
let pcHost = UserDefaults.standard.string(forKey: "host") ?? "my-pc"

func encoded(_ script: String) -> String {
    let b64 = script.data(using: .utf16LittleEndian)!.base64EncodedString()
    return "powershell -NoProfile -NonInteractive -EncodedCommand \(b64)"
}

/// Runs a program and returns its exit code, output and error text. Call off the main thread.
func run(_ tool: String, _ args: [String]) -> (Int32, Data, String) {
    let p = Process(), out = Pipe(), err = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = out
    p.standardError = err
    do { try p.run() } catch { return (-1, Data(), error.localizedDescription) }
    var errData = Data()
    let group = DispatchGroup()
    DispatchQueue.global().async(group: group) { errData = err.fileHandleForReading.readDataToEndOfFile() }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    group.wait()
    p.waitUntilExit()
    return (p.terminationStatus, data, String(decoding: errData, as: UTF8.self))
}

func remote(_ script: String) -> (Int32, Data, String) {
    let setup = "$ProgressPreference='SilentlyContinue'; [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false\n"
    return run("/usr/bin/ssh", ["-o", "BatchMode=yes", pcHost, encoded(setup + script)])
}

final class Link: ObservableObject {
    @Published var status: Status?
    @Published var drives: [Drive] = []  // kept while reconnecting
    @Published var testing = false
    @Published var ping: String?
    @Published var message = ""
    @Published var copying = false
    private var process: Process?
    private var buffer = Data()
    private var lastBeat = Date.distantPast
    private var started = Date.distantPast
    private var nextTry = Date.distantPast
    private var tries = 0
    private var announced: Bool?
    private var sigterm: DispatchSourceSignal?

    init() {
        // Close the connection too when macOS ends the app, and clear one left by a crash.
        signal(SIGTERM, SIG_IGN)
        sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm?.setEventHandler { NSApp.terminate(nil) }
        sigterm?.resume()
        _ = run("/usr/bin/pkill", ["-f", "^/usr/bin/ssh .*Tag=pclink"])
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        connect()
        if CommandLine.arguments.contains("--browse") { DispatchQueue.main.async { BrowserWindow.show(self) } }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.watch() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.process?.terminate()
        }
    }

    private func connect() {
        guard let url = Bundle.main.url(forResource: "heartbeat", withExtension: "ps1"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-o", "Tag=pclink", "-o", "BatchMode=yes", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2", pcHost, encoded(script)]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        buffer = Data()
        started = Date()
        tries += 1
        nextTry = Date().addingTimeInterval(tries < 4 ? 2 : 15)
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { if self?.process === p { self?.receive(d) } }
        }
        process = p
        do { try p.run() } catch { process = nil }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<nl])
            buffer = Data(buffer[buffer.index(after: nl)...])
            guard let s = try? JSONDecoder().decode(Status.self, from: line) else { continue }
            let first = status == nil
            lastBeat = Date()
            tries = 0
            status = s
            drives = s.drives
            if first { measure(); announce(true) }
        }
    }

    /// Looks only at the open connection; it does not contact the PC. Reconnects if the connection was lost.
    private func watch() {
        let now = Date()
        if status != nil && now.timeIntervalSince(lastBeat) > 15 { status = nil; ping = nil; announce(false) }
        if process?.isRunning == true {
            if now.timeIntervalSince(max(lastBeat, started)) < 20 { return }
            process?.terminate()
        }
        if now >= nextTry { connect() }
    }

    /// The Test connection button: runs one real command on the PC.
    func test() {
        testing = true
        message = "Testing…"
        if process?.isRunning != true { connect() }
        let begin = Date()
        DispatchQueue.global().async {
            let (code, data, err) = remote("[Console]::Out.Write($env:COMPUTERNAME)")
            let seconds = String(format: "%.1f", Date().timeIntervalSince(begin))
            DispatchQueue.main.async {
                self.testing = false
                self.message = code == 0
                    ? "Connection works: \(String(decoding: data, as: UTF8.self)) answered in \(seconds) s."
                    : "No answer from the PC. \(err.trimmingCharacters(in: .whitespacesAndNewlines))"
                self.measure()
            }
        }
    }

    private func announce(_ up: Bool) {
        if announced == up { return }
        announced = up
        let c = UNMutableNotificationContent()
        c.title = up ? "Connected to your PC" : "PC disconnected"
        c.body = up ? "Via \(status?.route ?? "")" : "Trying to reconnect."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "link", content: c, trigger: nil))
    }

    private func measure() {
        guard let address = status?.address else { return }
        DispatchQueue.global().async {
            let text = String(decoding: run("/sbin/ping", ["-c", "1", "-t", "2", address]).1, as: UTF8.self)
            let ms = text.range(of: #"time=[0-9.]+"#, options: .regularExpression)
                .flatMap { Double(text[$0].dropFirst(5)) }.map { "\(max(1, Int($0.rounded()))) ms" }
            DispatchQueue.main.async { if self.status != nil { self.ping = ms } }
        }
    }

    func send() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.message = "Choose a file or folder to copy to the PC's Desktop"
        panel.prompt = "Copy to PC"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        copying = true
        message = "Copying \(url.lastPathComponent)…"
        DispatchQueue.global().async {
            let name = Data(url.lastPathComponent.utf8).base64EncodedString()
            // Pick a name that is free on the PC, so nothing is overwritten.
            let (code, data, err) = remote("""
            $n = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\(name)'))
            $d = [Environment]::GetFolderPath('Desktop'); $b = [IO.Path]::GetFileNameWithoutExtension($n); $e = [IO.Path]::GetExtension($n)
            $t = Join-Path $d $n; $i = 2
            while (Test-Path -LiteralPath $t) { $t = Join-Path $d "$b $i$e"; $i++ }
            [Console]::Out.Write($t)
            """)
            guard code == 0, !data.isEmpty else { return self.done("Copy failed: \(err)") }
            let target = String(decoding: data, as: UTF8.self)
            let r = run("/usr/bin/scp", ["-r", "-q", "-o", "BatchMode=yes", url.path, "\(pcHost):/" + target.replacingOccurrences(of: "\\", with: "/")])
            self.done(r.0 == 0 ? "Copied to the PC's Desktop: \(target.split(separator: "\\").last ?? "")" : "Copy failed: \(r.2)")
        }
    }

    /// Copies files and folders to this Mac's Downloads. Never overwrites: a taken name gets a number.
    func get(_ items: [PCItem]) {
        guard !items.isEmpty, !copying else { return }
        copying = true
        DispatchQueue.global().async {
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            var failed: [String] = [], saved = ""
            for (n, f) in items.enumerated() {
                DispatchQueue.main.async {
                    self.message = items.count == 1 ? "Copying \(f.name)…" : "Copying \(n + 1) of \(items.count): \(f.name)…"
                }
                let ext = f.folder ? "" : (f.name as NSString).pathExtension
                let base = f.folder ? f.name : (f.name as NSString).deletingPathExtension
                var target = dir.appendingPathComponent(f.name), i = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = dir.appendingPathComponent("\(base) \(i)" + (ext.isEmpty ? "" : ".\(ext)"))
                    i += 1
                }
                var path = f.path.replacingOccurrences(of: "\\", with: "/")
                for c in ["[", "]", "*", "?"] { path = path.replacingOccurrences(of: c, with: "\\" + c) }
                let r = run("/usr/bin/scp", ["-r", "-q", "-o", "BatchMode=yes", "\(pcHost):/" + path, target.path])
                if r.0 == 0 { saved = target.lastPathComponent } else { failed.append("\(f.name): \(r.2)") }
            }
            if !failed.isEmpty { self.done("Could not copy \(failed.count) of \(items.count). \(failed[0])") }
            else { self.done(items.count == 1 ? "Saved in Downloads: \(saved)" : "Saved \(items.count) items in Downloads") }
        }
    }

    private func done(_ text: String) {
        DispatchQueue.main.async { self.copying = false; self.message = text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func openClaude() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Claude Code.command")
        // Starts in the home folder. Change it with: defaults write local.pclink.mac claudeFolder /some/folder
        let folder = UserDefaults.standard.string(forKey: "claudeFolder") ?? NSHomeDirectory()
        let quoted = "'" + folder.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try? "#!/bin/zsh\ncd \(quoted)\nclear\nexec zsh -lic claude\n".write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }

    var color: NSColor {
        guard let s = status else { return .systemRed }
        return s.route == "Tailscale" ? .systemBlue : .systemGreen
    }
}

func dot(_ color: NSColor) -> NSImage {
    let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
        color.setFill()
        NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
        return true
    }
    image.isTemplate = false
    return image
}

struct Panel: View {
    @ObservedObject var link: Link
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Circle().fill(Color(nsColor: link.color)).frame(width: 12, height: 12)
                Text(link.status == nil ? "Not connected" : "Connected to your PC").font(.headline)
            }
            if let s = link.status {
                Text(s.host).foregroundStyle(.secondary)
                Text("Via \(s.route)" + (link.ping.map { " · \($0)" } ?? ""))
                Text(activity(s))
                Divider()
                ForEach(s.drives, id: \.name) { d in
                    HStack { Text(d.name); Spacer(); Text("\(d.freeGB) GB free").foregroundStyle(.secondary) }
                }
            } else {
                Text("Trying to reach the PC. Check that it is on and awake.").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Button("Open Claude Code") { link.openClaude() }
                Button("Open PC session") { NSWorkspace.shared.open(URL(string: "https://claude.ai/code")!) }
                    .help("Opens claude.ai/code, where Claude sessions running on the PC are listed")
            }
            Button("Test connection") { link.test() }.disabled(link.testing)
            HStack {
                Button("Send file…") { link.send() }
                Button("Get files…") { BrowserWindow.show(link) }
            }.disabled(link.copying)
            if !link.message.isEmpty {
                Text(link.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Toggle("Start at login", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { link.message = error.localizedDescription }
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 290)
    }

    func activity(_ s: Status) -> String {
        if s.busy { return "Working on the PC now" }
        if s.last == 0 { return "Idle" }
        return "Last command: " + Date(timeIntervalSince1970: s.last).formatted(date: .omitted, time: .shortened)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        defer { NSLog("Start at login: \(SMAppService.mainApp.status == .enabled)") }
        // Turn on "start at login" the first time only, so switching it off sticks.
        if !UserDefaults.standard.bool(forKey: "loginSet") {
            do { try SMAppService.mainApp.register(); UserDefaults.standard.set(true, forKey: "loginSet") }
            catch { NSLog("Start at login failed: \(error)") }
        }
    }
}

@main
struct PCLinkApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var link = Link()
    var body: some Scene {
        MenuBarExtra {
            Panel(link: link)
        } label: {
            Image(nsImage: dot(link.color))
            Text("PC")
        }
        .menuBarExtraStyle(.window)
    }
}
