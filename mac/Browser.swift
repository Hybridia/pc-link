import AppKit
import SwiftUI

struct PCItem: Decodable, Identifiable, Hashable {
    let path: String, name: String
    let folder: Bool
    let size: Int64
    let modified: Double
    var id: String { path }
    var sizeText: String { folder ? "" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
    var dateText: String { Date(timeIntervalSince1970: modified).formatted(date: .abbreviated, time: .shortened) }
}
struct Listing: Decodable { let path: String; let parent: String; let error: String; let items: [PCItem] }

/// `place` is a full path, or one of Desktop, Downloads and Documents.
func listScript(_ place: String) -> String {
    #"""
    $p = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('\#(Data(place.utf8).base64EncodedString())'))
    if ($p -eq 'Downloads') { $p = "$HOME\Downloads" }
    elseif ($p -eq 'Desktop' -or $p -eq 'Documents') { $p = [Environment]::GetFolderPath($(if ($p -eq 'Desktop') { 'Desktop' } else { 'MyDocuments' })) }
    $err = ''; $items = @()
    try {
        $items = @(Get-ChildItem -LiteralPath $p -ErrorAction Stop | ForEach-Object {
            @{ path = $_.FullName; name = $_.Name; folder = [bool]$_.PSIsContainer
               size = $(if ($_.PSIsContainer) { 0 } else { $_.Length })
               modified = ([DateTimeOffset]$_.LastWriteTime).ToUnixTimeSeconds() } })
    } catch { $err = $_.Exception.Message }
    $up = [IO.Path]::GetDirectoryName($p); if (-not $up) { $up = '' }
    [Console]::Out.Write((ConvertTo-Json -InputObject @{ path = $p; parent = $up; error = $err; items = $items } -Compress -Depth 4))
    """#
}

final class Browser: ObservableObject {
    @Published var path = ""
    @Published var parent = ""
    @Published var items: [PCItem] = []
    @Published var error = ""
    @Published var loading = false
    private var request = 0

    func open(_ place: String) {
        request += 1
        let mine = request
        loading = true
        DispatchQueue.global().async {
            let (_, data, err) = remote(listScript(place))
            let result = try? JSONDecoder().decode(Listing.self, from: data)
            DispatchQueue.main.async {
                guard mine == self.request else { return }  // a newer folder was opened meanwhile
                self.loading = false
                guard let r = result else { self.error = "Could not read the PC. \(err)"; return }
                if !r.error.isEmpty { self.error = r.error; return }  // stay in the current folder
                self.error = ""
                (self.path, self.parent, self.items) = (r.path, r.parent, r.items)
            }
        }
    }
}

struct BrowserView: View {
    @ObservedObject var link: Link
    @StateObject private var browser = Browser()
    @State private var selection = Set<String>()
    @State private var search = ""
    @State private var order = [KeyPathComparator(\PCItem.modified, order: .reverse)]

    private var shown: [PCItem] {
        let found = search.isEmpty ? browser.items : browser.items.filter { $0.name.localizedCaseInsensitiveContains(search) }
        let sorted = found.sorted(using: order)
        return sorted.filter(\.folder) + sorted.filter { !$0.folder }
    }
    private var chosen: [PCItem] { shown.filter { selection.contains($0.id) } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Folders").font(.caption).foregroundStyle(.secondary)
                place("Desktop", "menubar.dock.rectangle", "Desktop")
                place("Downloads", "arrow.down.circle", "Downloads")
                place("Documents", "doc", "Documents")
                Text("Drives").font(.caption).foregroundStyle(.secondary).padding(.top, 10)
                ForEach(link.drives, id: \.name) { place($0.name, "internaldrive", $0.name + "\\") }
                Spacer()
            }
            .padding(12)
            .frame(width: 150, alignment: .leading)
            Divider()
            VStack(spacing: 0) {
                HStack {
                    Button { go(browser.parent) } label: { Image(systemName: "chevron.up") }
                        .help("Up one folder").disabled(browser.parent.isEmpty)
                    Button { go(browser.path) } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh").disabled(browser.path.isEmpty)
                    Text(browser.path).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                    Spacer()
                    if browser.loading { ProgressView().controlSize(.small) }
                    TextField("Search this folder", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
                }
                .padding(10)
                Table(shown, selection: $selection, sortOrder: $order) {
                    TableColumn("Name", value: \.name) { i in
                        Label(i.name, systemImage: i.folder ? "folder.fill" : "doc").lineLimit(1)
                    }
                    TableColumn("Size", value: \.size) { Text($0.sizeText).foregroundStyle(.secondary) }.width(80)
                    TableColumn("Changed", value: \.modified) { Text($0.dateText).foregroundStyle(.secondary) }.width(150)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    Button("Copy to Mac") { copy(ids) }.disabled(ids.isEmpty || link.copying)
                } primaryAction: { ids in
                    // Double-click: open a folder, copy a file.
                    if ids.count == 1, let i = browser.items.first(where: { ids.contains($0.id) }), i.folder { go(i.path) } else { copy(ids) }
                }
                Divider()
                HStack {
                    Text(footer).font(.callout).foregroundStyle(browser.error.isEmpty ? Color.secondary : .red).lineLimit(2)
                    Spacer()
                    Button("Show Downloads") {
                        NSWorkspace.shared.open(FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
                    }
                    Button(chosen.count > 1 ? "Copy \(chosen.count) to Mac" : "Copy to Mac") { link.get(chosen) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(chosen.isEmpty || link.copying)
                }
                .padding(10)
            }
        }
        .frame(minWidth: 720, minHeight: 420)
        .onAppear { go("Downloads") }
    }

    private var footer: String {
        if !browser.error.isEmpty { return browser.error }
        if !link.message.isEmpty { return link.message }
        return "\(shown.count) items"
    }
    private func go(_ place: String) { selection = []; search = ""; link.message = ""; browser.open(place) }
    private func copy(_ ids: Set<String>) { if !link.copying { link.get(browser.items.filter { ids.contains($0.id) }) } }
    private func place(_ title: String, _ symbol: String, _ target: String) -> some View {
        Button { go(target) } label: { Label(title, systemImage: symbol) }.buttonStyle(.plain).padding(.vertical, 3)
    }
}

enum BrowserWindow {
    private static var window: NSWindow?
    static func show(_ link: Link) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 540),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Files on your PC"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: BrowserView(link: link))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
