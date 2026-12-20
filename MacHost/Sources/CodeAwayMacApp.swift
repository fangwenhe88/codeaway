import SwiftUI
import Darwin

@main
struct CodeAwayMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(id: "host") {
            MacHostView()
        }
        .defaultSize(width: 620, height: 720)
        .windowResizability(.contentSize)

        MenuBarExtra("CodeAway Host", systemImage: "terminal.fill") {
            MenuBarMenuView()
        }

        Settings {
            MacSettingsView()
        }
    }
}

struct MenuBarMenuView: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Host running · port 18417")
        Divider()
        Button("Open Host Window") {
            openWindow(id: "host")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit CodeAway Host") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Start the local HTTP server (also publishes Bonjour _codeaway._tcp)
        do {
            try HTTPWSServer.shared.start()
            print("[CodeAwayMac] Host ready — waiting for iPhone connection")
        } catch {
            print("[CodeAwayMac] Failed to start host server: \(error)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HTTPWSServer.shared.stop()
        AgentProcessManager.shared.stopAll()
    }
}

// MARK: - Host window

struct MacHostView: View {
    @State private var selectedEngine: AgentEngine = .codex
    @State private var workingDirectory: String = NSHomeDirectory()
    @State private var enginePaths: [AgentEngine: String] = [:]
    @State private var localIP: String = "-"

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                header

                statusCard

                engineCard

                stepsCard

                Spacer(minLength: 0)
            }
            .padding(28)
        }
        .frame(width: 620, height: 720)
        .background(backgroundGradient)
        .onAppear {
            localIP = localIPAddress() ?? "-"
            selectedEngine = HostConfig.shared.engine
            workingDirectory = HostConfig.shared.workingDirectory
            probeEngines()
        }
        .onChange(of: selectedEngine) { _, newValue in
            HostConfig.shared.engine = newValue
        }
        .onChange(of: workingDirectory) { _, newValue in
            HostConfig.shared.workingDirectory = newValue
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 18)
                    .fill(Color.cyan.opacity(0.18))
                    .frame(width: 64, height: 64)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.cyan)
            }
            Text("CodeAway Host")
                .font(.system(size: 28, weight: .bold))
            Text("Let your iPhone control the AI coding engine on this Mac")
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    // MARK: Status card

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("Connection", systemImage: "wifi")

            HStack(spacing: 8) {
                Circle().fill(.green).frame(width: 8, height: 8)
                Text("Running · waiting for iPhone")
            }

            Divider().overlay(Color.white.opacity(0.15))

            HStack {
                Text("Bonjour service")
                Spacer()
                Text("_codeaway._tcp")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Local address")
                Spacer()
                Text("\(localIP):18417")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .cardBackground()
    }

    // MARK: Engine card

    private var engineCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            cardTitle("AI Engine", systemImage: "cpu")

            Picker("Engine", selection: $selectedEngine) {
                ForEach(AgentEngine.allCases, id: \.self) { engine in
                    Text(engine.displayName).tag(engine)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField("Project directory", text: $workingDirectory)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(AgentEngine.allCases, id: \.self) { engine in
                    HStack(spacing: 8) {
                        Image(systemName: enginePaths[engine] == nil ? "xmark.circle" : "checkmark.circle.fill")
                            .foregroundStyle(enginePaths[engine] == nil ? Color.secondary : Color.green)
                        Text(engine.displayName)
                            .font(.callout)
                        Spacer()
                        Text(engine.binaryName)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if let path = enginePaths[engine] {
                            Text((path as NSString).deletingLastPathComponent)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 160, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .cardBackground()
    }

    // MARK: Steps card

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardTitle("Connect your iPhone", systemImage: "iphone")

            stepRow("1", "Keep this window open on your Mac.")
            stepRow("2", "Make sure your iPhone is on the same Wi-Fi network.")
            stepRow("3", "In CodeAway on iPhone, tap the gear → Add Host, then choose this Mac.")
            stepRow("4", "No Mac found? Enter \(localIP) with port 18417 manually.")
        }
        .cardBackground()
    }

    private func stepRow(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .frame(width: 22, height: 22)
                .background(Color.cyan.opacity(0.25))
                .clipShape(Circle())
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func cardTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .foregroundStyle(.white.opacity(0.9))
    }

    private var backgroundGradient: some View {
        LinearGradient(
            colors: [Color(red: 0.05, green: 0.07, blue: 0.16), Color(red: 0.12, green: 0.09, blue: 0.30)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }

    // MARK: Helpers

    private func probeEngines() {
        for engine in AgentEngine.allCases {
            enginePaths[engine] = EngineProbe.locate(engine.binaryName)
        }
    }

    private func localIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            guard let addr = interface.ifa_addr else { continue }
            let family = addr.pointee.sa_family
            if family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                        address = String(cString: hostname)
                        break
                    }
                }
            }
        }
        return address
    }
}

// MARK: - Engine probing

enum EngineProbe {
    static func locate(_ binary: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", "command -v \(binary)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try? process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.isEmpty ? nil : out
    }
}

extension View {
    func cardBackground() -> some View {
        self
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
    }
}

struct MacSettingsView: View {
    @AppStorage("apiKey") private var apiKey: String = ""
    @AppStorage("allowLAN") private var allowLAN: Bool = true
    @AppStorage("endToEndEncryption") private var endToEndEncryption: Bool = true

    var body: some View {
        Form {
            Section("API Key") {
                SecureField("sk-...", text: $apiKey)
                Text("Stored locally on this Mac only. Never uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Network") {
                Toggle("Allow local network connections", isOn: $allowLAN)
                Toggle("End-to-end encryption (Noise IK)", isOn: $endToEndEncryption)
            }
        }
        .padding()
        .frame(width: 480, height: 260)
        .navigationTitle("Settings")
        .onChange(of: apiKey) { _, newValue in
            HostConfig.shared.apiKey = newValue
        }
        .onAppear {
            HostConfig.shared.apiKey = apiKey
        }
    }
}
