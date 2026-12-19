import AppKit
import Carbon
import Foundation
import SwiftUI

// MARK: - Global Carbon Hotkeys (No Accessibility Permission Required)

final class GlobalHotkeyManager {
    static let shared = GlobalHotkeyManager()
    private var hotKeyRefs: [EventHotKeyRef?] = []
    private var handlerRef: EventHandlerRef?
    var onToggleFG: (() -> Void)?
    var onToggleBackend: (() -> Void)?

    func register() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, _) -> OSStatus in
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr else { return err }
                DispatchQueue.main.async {
                    if hkID.id == 1 {
                        GlobalHotkeyManager.shared.onToggleFG?()
                    } else if hkID.id == 2 {
                        GlobalHotkeyManager.shared.onToggleBackend?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &handlerRef
        )
        guard status == noErr else { return }

        let sig: OSType = 0x53574647 // 'SWFG'
        let mods = UInt32(optionKey | shiftKey)

        // Option + Shift + F -> Toggle FrameGen ON/OFF
        var ref1: EventHotKeyRef?
        let id1 = EventHotKeyID(signature: sig, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_F), mods, id1, GetApplicationEventTarget(), 0, &ref1) == noErr {
            hotKeyRefs.append(ref1)
        }

        // Option + Shift + B -> Toggle ANE <-> GPU Backend
        var ref2: EventHotKeyRef?
        let id2 = EventHotKeyID(signature: sig, id: 2)
        if RegisterEventHotKey(UInt32(kVK_ANSI_B), mods, id2, GetApplicationEventTarget(), 0, &ref2) == noErr {
            hotKeyRefs.append(ref2)
        }
    }

    func unregister() {
        for ref in hotKeyRefs {
            if let r = ref { UnregisterEventHotKey(r) }
        }
        hotKeyRefs.removeAll()
        if let h = handlerRef {
            RemoveEventHandler(h)
            handlerRef = nil
        }
    }
}

// MARK: - Booster Controller

enum BoosterPreset: String, CaseIterable, Identifiable {
    case native60 = "native60"
    case eco60 = "eco60"
    case quality = "quality"
    case custom = "custom"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .native60: return "ネイティブ60"
        case .eco60: return "ANE 60fps"
        case .quality: return "完全無劣化"
        case .custom: return "カスタム"
        }
    }
}

final class BoosterController: ObservableObject {
    static let shared = BoosterController()

    // Persisted user settings
    @AppStorage("preset") var presetRaw: String = BoosterPreset.native60.rawValue
    @AppStorage("optEnabled") var optEnabled: Bool = true
    @AppStorage("renderScale") var renderScale: Double = 0.75
    @AppStorage("oceanCull") var oceanCull: Bool = true
    @AppStorage("objCullDist") var objCullDist: Int = 1200
    @AppStorage("disableVsync") var disableVsync: Bool = true
    @AppStorage("ssaoHalfRate") var ssaoHalfRate: Bool = true
    @AppStorage("fgEnabled") var fgEnabled: Bool = false
    @AppStorage("fgBackend") var fgBackend: String = "ane"
    @AppStorage("uiSplit") var uiSplit: Bool = true
    @AppStorage("fpsCap") var fpsCap: Int = 0
    @AppStorage("gamePath") var gamePath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/Steam/steamapps/common/Stormworks/stormworks.app/Contents/MacOS/build_osx"
    }()

    // Live runtime state
    @Published var isRunning: Bool = false
    @Published var isLaunching: Bool = false
    @Published var statusText: String = "待機中"
    @Published var errorMessage: String? = nil

    @Published var liveFgOn: Bool = true
    @Published var liveBackend: String = "ANE"
    @Published var liveInFps: Double = 0
    @Published var liveOutFps: Double = 0
    @Published var liveRatio: Double = 1.0
    @Published var liveAneMs: Double = 0
    @Published var liveGpuMs: Double = 0
    @Published var liveUiMode: String = "UI:SPLIT"
    @Published var logs: [String] = []

    private var helperProc: Process?
    private var gameProc: Process?
    private var helperPipe: Pipe?
    private var gamePipe: Pipe?

    private init() {
        GlobalHotkeyManager.shared.onToggleFG = { [weak self] in
            self?.toggleFG()
        }
        GlobalHotkeyManager.shared.onToggleBackend = { [weak self] in
            self?.toggleBackend()
        }
        GlobalHotkeyManager.shared.register()
    }

    var preset: BoosterPreset {
        get { BoosterPreset(rawValue: presetRaw) ?? .native60 }
        set {
            presetRaw = newValue.rawValue
            applyPreset(newValue)
            objectWillChange.send()
        }
    }

    func applyPreset(_ p: BoosterPreset) {
        switch p {
        case .native60:
            optEnabled = true
            renderScale = 0.75
            oceanCull = true
            objCullDist = 1200
            disableVsync = true
            ssaoHalfRate = true
            fgEnabled = false
            fgBackend = "ane"
            uiSplit = true
            fpsCap = 0
        case .eco60:
            optEnabled = true
            renderScale = 0.75
            oceanCull = true
            objCullDist = 0
            disableVsync = true
            ssaoHalfRate = true
            fgEnabled = true
            fgBackend = "ane"
            uiSplit = true
            fpsCap = 30
        case .quality:
            optEnabled = true
            renderScale = 0.75
            oceanCull = true
            objCullDist = 0
            disableVsync = true
            ssaoHalfRate = true
            fgEnabled = false
            fgBackend = "ane"
            uiSplit = true
            fpsCap = 0
        case .custom:
            break
        }
    }

    func markCustom() {
        if presetRaw != BoosterPreset.custom.rawValue {
            presetRaw = BoosterPreset.custom.rawValue
            objectWillChange.send()
        }
    }

    private func resourceURL(_ name: String) -> URL? {
        Bundle.main.resourceURL?.appendingPathComponent(name)
    }

    func appendLog(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        DispatchQueue.main.async {
            self.logs.append(trimmed)
            if self.logs.count > 100 {
                self.logs.removeFirst(self.logs.count - 100)
            }
            self.parseTelemetryLine(trimmed)
        }
    }

    private func parseTelemetryLine(_ line: String) {
        if line.contains("HOTKEY FG=ON") {
            liveFgOn = true
            statusText = "実行中 (FG ON)"
            return
        }
        if line.contains("HOTKEY FG=OFF") {
            liveFgOn = false
            statusText = "実行中 (FG 一時停止)"
            return
        }
        if line.contains("HOTKEY BACKEND=ANE") {
            liveBackend = "ANE"
            return
        }
        if line.contains("HOTKEY BACKEND=GPU") {
            liveBackend = "GPU"
            return
        }
        // Parse optimization mod FPS: [sw_mac_opt|OPT] FPS: 60.0 | ...
        if line.hasPrefix("[sw_mac_opt|") {
            if let fps = extractDouble(line, after: "FPS:") {
                if !fgEnabled || !liveFgOn {
                    liveInFps = fps
                    liveOutFps = fps
                    liveRatio = 1.0
                } else if liveInFps < 0.1 {
                    liveInFps = fps
                }
            }
            return
        }
        // Parse: [sw_metal_fg|ANE-RIFE2x|UI:SPLIT] IN: 27.7 fps -> OUT: 55.4 fps (2.00x) | ANE: 6.18 ms | warp GPU: 0.94 ms | ...
        guard line.hasPrefix("[sw_metal_fg|") else { return }
        if line.contains("ANE-RIFE2x") {
            liveFgOn = true
            liveBackend = "ANE"
        } else if line.contains("|FG2x|") {
            liveFgOn = true
            liveBackend = "GPU"
        } else if line.contains("|PASS|") {
            liveFgOn = false
        }
        if line.contains("UI:SPLIT") {
            liveUiMode = "UI分離"
        } else if line.contains("UI:MERGED") {
            liveUiMode = "UI統合"
        }
        if let v = extractDouble(line, after: "IN:") { liveInFps = v }
        if let v = extractDouble(line, after: "OUT:") { liveOutFps = v }
        if liveInFps > 0.1 { liveRatio = liveOutFps / liveInFps }
        if let v = extractDouble(line, after: "ANE:") {
            liveAneMs = v
        } else {
            liveAneMs = 0
        }
        if let v = extractDouble(line, after: "GPU:") { liveGpuMs = v }
    }

    private func extractDouble(_ s: String, after marker: String) -> Double? {
        guard let r = s.range(of: marker) else { return nil }
        let sub = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let token = sub.prefix { $0.isNumber || $0 == "." }
        return Double(token)
    }

    func pickGameBinary() {
        let panel = NSOpenPanel()
        panel.title = "Stormworks の build_osx を選択"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: gamePath).deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            gamePath = url.path
            objectWillChange.send()
        }
    }

    func launch() {
        guard !isRunning && !isLaunching else { return }
        errorMessage = nil

        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: gamePath) else {
            errorMessage = "Stormworks 実行ファイルが見つかりません:\n\(gamePath)"
            return
        }
        guard let optDylib = resourceURL("libsw_mac_opt.dylib"),
              let capDylib = resourceURL("libsw_gl_capture.dylib"),
              let helperBin = resourceURL("sw_metal_helper"),
              let modelDir = resourceURL("RIFE_v425_lite_320x192.mlmodelc") else {
            errorMessage = "アプリ内リソースが不足しています。再ビルドしてください。"
            return
        }

        isLaunching = true
        statusText = "起動中..."
        logs.removeAll()
        liveInFps = 0
        liveOutFps = 0
        liveRatio = 1.0
        liveAneMs = 0
        liveGpuMs = 0
        liveFgOn = fgEnabled
        liveBackend = (fgBackend == "ane") ? "ANE" : "GPU"
        liveUiMode = uiSplit ? "UI分離" : "UI統合"

        // Terminate any stale helper from previous crashed session
        let killer = Process()
        killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        killer.arguments = ["-9", "-f", "sw_metal_helper"]
        try? killer.run()
        killer.waitUntilExit()

        // 1) Launch Metal/ANE FrameGen helper if FG is enabled
        if fgEnabled {
            let hp = Process()
            hp.executableURL = helperBin
            var hEnv = ProcessInfo.processInfo.environment
            hEnv["SW_FG_ENABLE"] = "1"
            hEnv["SW_FG_OVERLAY"] = "1"
            hEnv["SW_FG_BACKEND"] = fgBackend
            hEnv["SW_FG_MODEL_PATH"] = modelDir.path
            hp.environment = hEnv

            let pipe = Pipe()
            hp.standardError = pipe
            hp.standardOutput = pipe
            var hBuf = ""
            pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
                let data = fh.availableData
                guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return }
                hBuf += str
                while let nl = hBuf.firstIndex(of: "\n") {
                    let line = String(hBuf[..<nl])
                    hBuf.removeSubrange(...nl)
                    self?.appendLog(line)
                }
            }
            hp.terminationHandler = { [weak self] _ in
                pipe.fileHandleForReading.readabilityHandler = nil
                self?.appendLog("[launcher] sw_metal_helper exited")
            }

            do {
                try hp.run()
                self.helperProc = hp
                self.helperPipe = pipe
            } catch {
                isLaunching = false
                statusText = "起動失敗"
                errorMessage = "ヘルパー起動に失敗しました: \(error.localizedDescription)"
                return
            }
        }

        // Wait briefly for ANE warmup & Unix socket bind before launching Stormworks
        let delay: TimeInterval = fgEnabled ? 0.9 : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.launchGameProcess(optDylib: optDylib.path, capDylib: capDylib.path)
        }
    }

    private func launchGameProcess(optDylib: String, capDylib: String) {
        let gp = Process()
        let gameURL = URL(fileURLWithPath: gamePath)
        gp.executableURL = gameURL
        gp.currentDirectoryURL = gameURL.deletingLastPathComponent()

        var gEnv = ProcessInfo.processInfo.environment
        var dylibs: [String] = []
        if optEnabled {
            if let mimalloc = resourceURL("libmimalloc.dylib"),
               FileManager.default.fileExists(atPath: mimalloc.path) {
                dylibs.append(mimalloc.path)
            }
            dylibs.append(optDylib)
            gEnv["SW_OPT_ENABLE"] = "1"
            gEnv["SW_OPT_RENDER_SCALE"] = String(format: "%.2f", renderScale)
            gEnv["SW_OPT_OCEAN_CULL"] = oceanCull ? "1" : "0"
            gEnv["SW_OPT_OBJ_CULL_DIST"] = "\(objCullDist)"
            gEnv["SW_OPT_SHADOW_DIV"] = "1"
            gEnv["SW_OPT_ENV_DIV"] = "4"
            gEnv["SW_OPT_WATER_DIV"] = "2"
            gEnv["SW_OPT_SWAP_INTERVAL"] = disableVsync ? "0" : "-1"
            gEnv["SW_OPT_SSAO_DIV"] = ssaoHalfRate ? "2" : "1"
        }
        if fgEnabled {
            dylibs.append(capDylib)
            gEnv["SW_FG_UI_SPLIT"] = uiSplit ? "1" : "0"
            if fpsCap > 0 {
                gEnv["SW_FG_FPS_CAP"] = "\(fpsCap)"
            }
        }
        if !dylibs.isEmpty {
            gEnv["DYLD_INSERT_LIBRARIES"] = dylibs.joined(separator: ":")
        }
        gp.environment = gEnv

        let pipe = Pipe()
        gp.standardError = pipe
        gp.standardOutput = pipe
        var gBuf = ""
        pipe.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return }
            gBuf += str
            while let nl = gBuf.firstIndex(of: "\n") {
                let line = String(gBuf[..<nl])
                gBuf.removeSubrange(...nl)
                if line.contains("[sw_mac_opt") || line.contains("[sw_gl_capture]") {
                    self?.appendLog(line)
                }
            }
        }
        gp.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self?.appendLog("[launcher] Stormworks exited -> cleaning up helper")
                self?.stopHelperOnly()
                self?.gameProc = nil
                self?.gamePipe = nil
                self?.isRunning = false
                self?.isLaunching = false
                self?.statusText = "待機中"
            }
        }

        do {
            try gp.run()
            self.gameProc = gp
            self.gamePipe = pipe
            self.isLaunching = false
            self.isRunning = true
            self.statusText = fgEnabled ? "実行中 (FG ON)" : "実行中 (最適化のみ)"
        } catch {
            stopHelperOnly()
            isLaunching = false
            statusText = "起動失敗"
            errorMessage = "Stormworks の起動に失敗しました: \(error.localizedDescription)"
        }
    }

    func toggleFG() {
        guard isRunning, let hp = helperProc, hp.isRunning else { return }
        kill(hp.processIdentifier, SIGUSR1)
        // Also pause/resume the base FPS cap inside Stormworks so FG OFF runs at full native FPS!
        if let gp = gameProc, gp.isRunning {
            kill(gp.processIdentifier, SIGUSR1)
        }
        NSSound(named: NSSound.Name("Pop"))?.play()
    }

    func toggleBackend() {
        guard isRunning, let hp = helperProc, hp.isRunning else { return }
        kill(hp.processIdentifier, SIGUSR2)
        NSSound(named: NSSound.Name("Tink"))?.play()
    }

    private func stopHelperOnly() {
        if let hp = helperProc, hp.isRunning {
            hp.terminate()
        }
        helperProc = nil
        helperPipe = nil
    }

    func stopAll() {
        if let gp = gameProc, gp.isRunning {
            gp.terminate()
        }
        stopHelperOnly()
        isRunning = false
        isLaunching = false
        statusText = "待機中"
    }
}

// MARK: - SwiftUI Views

struct TelemetryCard: View {
    @ObservedObject var ctrl: BoosterController

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("フレームレート")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                if ctrl.isRunning && ctrl.liveOutFps > 0.1 {
                    if ctrl.fgEnabled && ctrl.liveFgOn {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(String(format: "%.0f", ctrl.liveInFps))
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundColor(.secondary)
                            Image(systemName: "arrow.right")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            Text(String(format: "%.0f fps", ctrl.liveOutFps))
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundColor(.cyan)
                        }
                    } else {
                        Text(String(format: "%.0f fps", ctrl.liveOutFps))
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                    }
                } else {
                    Text(ctrl.isRunning ? "計測中..." : "-- fps")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    if ctrl.isRunning && ctrl.fgEnabled {
                        BadgeView(
                            text: ctrl.liveFgOn ? "\(ctrl.liveBackend) 2x" : "FG OFF",
                            color: ctrl.liveFgOn ? (ctrl.liveBackend == "ANE" ? .teal : .blue) : .orange
                        )
                        BadgeView(text: ctrl.liveUiMode, color: .indigo)
                    } else {
                        BadgeView(text: ctrl.statusText, color: ctrl.isRunning ? .green : .gray)
                    }
                }
                if ctrl.isRunning && ctrl.liveOutFps > 0.1 {
                    Text(
                        ctrl.liveBackend == "ANE" && ctrl.liveFgOn
                        ? String(format: "ANE %.1f ms  |  GPU %.1f ms", ctrl.liveAneMs, ctrl.liveGpuMs)
                        : String(format: "GPU %.1f ms", ctrl.liveGpuMs)
                    )
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(NSColor.controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}

struct BadgeView: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundColor(color)
    }
}

struct ContentView: View {
    @ObservedObject var ctrl = BoosterController.shared
    @State private var showLogs = false

    private let scaleChoices: [(String, Double)] = [
        ("55%", 0.55), ("65%", 0.65), ("75%", 0.75), ("85%", 0.85), ("100%", 1.00)
    ]
    private let cullDistChoices: [(String, Int)] = [
        ("OFF", 0), ("2km", 2000), ("1.2km", 1200), ("800m", 800)
    ]
    private let fpsCapChoices: [(String, Int)] = [
        ("30 (→60)", 30), ("45 (→90)", 45), ("60", 60), ("無制限", 0)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(LinearGradient(colors: [Color.blue, Color.teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 34, height: 34)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.yellow)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("StorMac Accelerator")
                        .font(.system(size: 15, weight: .bold))
                    Text("OpenGL最適化 + Apple Neural Engine 2x フレーム生成")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // Live Telemetry
            TelemetryCard(ctrl: ctrl)

            // Presets
            VStack(alignment: .leading, spacing: 6) {
                Text("プリセット")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Picker("", selection: Binding(
                    get: { ctrl.preset },
                    set: { ctrl.preset = $0 }
                )) {
                    ForEach(BoosterPreset.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(ctrl.isRunning || ctrl.isLaunching)
            }

            // Optimization Settings
            GroupBox(label: Label("レンダリング最適化 (OpenGL)", systemImage: "gauge.with.dots.needle.67percent").font(.caption.bold())) {
                VStack(spacing: 8) {
                    Toggle("最適化Modを有効化（マルチプレイ安全・物理無変更）", isOn: Binding(
                        get: { ctrl.optEnabled },
                        set: { ctrl.optEnabled = $0; ctrl.markCustom() }
                    ))
                    .font(.system(size: 12))

                    if ctrl.optEnabled {
                        HStack {
                            Text("内部レンダースケール")
                                .font(.system(size: 12))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ctrl.renderScale },
                                set: { ctrl.renderScale = $0; ctrl.markCustom() }
                            )) {
                                ForEach(scaleChoices, id: \.1) { item in
                                    Text(item.0).tag(item.1)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 220)
                        }

                        HStack {
                            Text("遠景メッシュカリング")
                                .font(.system(size: 12))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ctrl.objCullDist },
                                set: { ctrl.objCullDist = $0; ctrl.markCustom() }
                            )) {
                                ForEach(cullDistChoices, id: \.1) { item in
                                    Text(item.0).tag(item.1)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 220)
                        }

                        Toggle("海面フラスタムカリング（描画負荷を大幅削減）", isOn: Binding(
                            get: { ctrl.oceanCull },
                            set: { ctrl.oceanCull = $0; ctrl.markCustom() }
                        ))
                        .font(.system(size: 12))

                        HStack(spacing: 12) {
                            Toggle("VSync無効（30fps落ち防止）", isOn: Binding(
                                get: { ctrl.disableVsync },
                                set: { ctrl.disableVsync = $0; ctrl.markCustom() }
                            ))
                            .font(.system(size: 12))

                            Toggle("SSAO軽量化 (1/2)", isOn: Binding(
                                get: { ctrl.ssaoHalfRate },
                                set: { ctrl.ssaoHalfRate = $0; ctrl.markCustom() }
                            ))
                            .font(.system(size: 12))
                        }
                    }
                }
                .padding(.vertical, 4)
                .disabled(ctrl.isRunning || ctrl.isLaunching)
            }

            // Frame Generation Settings
            GroupBox(label: Label("フレーム生成 (Metal / ANE)", systemImage: "cpu").font(.caption.bold())) {
                VStack(spacing: 8) {
                    Toggle("2x フレーム生成を有効化", isOn: Binding(
                        get: { ctrl.fgEnabled },
                        set: { ctrl.fgEnabled = $0; ctrl.markCustom() }
                    ))
                    .font(.system(size: 12))

                    if ctrl.fgEnabled {
                        HStack {
                            Text("推論エンジン")
                                .font(.system(size: 12))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ctrl.fgBackend },
                                set: { ctrl.fgBackend = $0; ctrl.markCustom() }
                            )) {
                                Text("ANE (RIFE・省電力)").tag("ane")
                                Text("GPU (Metal LK)").tag("gpu")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        HStack {
                            Text("ベースFPS上限")
                                .font(.system(size: 12))
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ctrl.fpsCap },
                                set: { ctrl.fpsCap = $0; ctrl.markCustom() }
                            )) {
                                ForEach(fpsCapChoices, id: \.1) { item in
                                    Text(item.0).tag(item.1)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 240)
                        }

                        Toggle("DLSS風 UI分離（HUD・文字をネイティブ解像度で保持）", isOn: Binding(
                            get: { ctrl.uiSplit },
                            set: { ctrl.uiSplit = $0; ctrl.markCustom() }
                        ))
                        .font(.system(size: 12))
                    }
                }
                .padding(.vertical, 4)
                .disabled(ctrl.isRunning || ctrl.isLaunching)
            }

            // In-Game Hotkey Bar (also clickable while running!)
            HStack(spacing: 8) {
                Button(action: { ctrl.toggleFG() }) {
                    HStack(spacing: 5) {
                        Text("⌥⇧F")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)))
                        Text(ctrl.liveFgOn ? "FG 一時停止" : "FG 再開")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!ctrl.isRunning || !ctrl.fgEnabled)

                Button(action: { ctrl.toggleBackend() }) {
                    HStack(spacing: 5) {
                        Text("⌥⇧B")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.1)))
                        Text("ANE ↔ GPU 切替")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!ctrl.isRunning || !ctrl.fgEnabled)
            }

            // Error banner if any
            if let err = ctrl.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.1)))
            }

            // Launch / Stop + Path & Log Controls
            HStack(spacing: 10) {
                Button(action: {
                    if ctrl.isRunning {
                        ctrl.stopAll()
                    } else {
                        ctrl.launch()
                    }
                }) {
                    HStack {
                        Image(systemName: ctrl.isRunning ? "stop.fill" : "play.fill")
                        Text(ctrl.isLaunching ? "起動中..." : (ctrl.isRunning ? "Stormworks を終了" : "Stormworks を起動"))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(ctrl.isRunning ? .red : .accentColor)
                .disabled(ctrl.isLaunching)

                Button(action: { ctrl.pickGameBinary() }) {
                    Image(systemName: "folder")
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .help("Stormworks 実行ファイル (build_osx) の場所を変更")
                .disabled(ctrl.isRunning || ctrl.isLaunching)

                Button(action: { withAnimation { showLogs.toggle() } }) {
                    Image(systemName: "terminal")
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .help("動作ログを表示 / 非表示")
            }

            if showLogs {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(ctrl.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
                .frame(height: 110)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(NSColor.textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.1), lineWidth: 1))
            }
        }
        .padding(16)
        .frame(width: 470)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        GlobalHotkeyManager.shared.unregister()
        BoosterController.shared.stopAll()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

@main
struct StorMacAcceleratorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
