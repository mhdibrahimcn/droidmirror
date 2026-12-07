import AppKit
import SwiftUI

// MARK: - Root

struct RootView: View {
    @ObservedObject var model: AppModel
    @State private var hovering = ProcessInfo.processInfo.environment["DM_SHOW_CONTROLS"] != nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cornerRadius: CGFloat { model.phoneSize.width * 0.115 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TitleBar(model: model)
                .opacity(hovering || model.phase != .mirroring ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: hovering)

            HStack(alignment: .center, spacing: 10) {
            ZStack {
                switch model.phase {
                case .mirroring:
                    ScreenView(model: model, session: model.session)
                    if model.phoneAsleep {
                        SleepOverlay(name: model.deviceName) { model.wake() }
                            .transition(.opacity)
                    }
                    ShutterFlash(count: model.flashCount)
                    if let shot = model.screenshotPreview {
                        ScreenshotThumbnail(model: model, shot: shot, width: model.phoneSize.width * 0.34)
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity)
                                    .combined(with: .offset(x: 16, y: 16)),
                                removal: .opacity.combined(with: .offset(x: 30))))
                    }
                case .connecting(let name):
                    ConnectingView(name: name)
                case .pairing:
                    PairingView(model: model)
                case .failed(let message):
                    FailedView(model: model, message: message)
                case .welcome:
                    WelcomeView(model: model)
                }
            }
            .frame(width: model.phoneSize.width, height: model.phoneSize.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
            )
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: model.phase)
            .animation(.easeOut(duration: 0.25), value: model.phoneAsleep)
            // Two-layer shadow like a macOS window: a tight contact edge plus a soft ambient falloff.
            .shadow(color: .black.opacity(0.22), radius: 1.5, y: 1)
            .shadow(color: .black.opacity(0.30), radius: 22, y: 14)
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.22),
                       value: model.screenshotPreview?.id)

            SideControls(model: model)
                .opacity(model.phase == .mirroring && hovering ? 1 : 0)
                .offset(x: model.phase == .mirroring && hovering ? 0 : -8)
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: hovering)
                .allowsHitTesting(model.phase == .mirroring)
            }
        }
        // Room for the shadow so it fades out fully instead of being clipped at the window edge.
        .padding(.horizontal, 44)
        .padding(.top, 20)
        .padding(.bottom, 64)
        .modifier(ClearWindowBackground())
        .fixedSize()
        .onHover { if ProcessInfo.processInfo.environment["DM_SHOW_CONTROLS"] == nil { hovering = $0 } }
        .background(WindowConfigurator { model.disconnect() })
    }
}

// MARK: - Sleep overlay

struct SleepOverlay: View {
    let name: String
    let action: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
            VStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 30, weight: .medium))
                Text("\(name) is asleep")
                    .font(.system(size: 15, weight: .semibold))
                Text("Click anywhere to wake it")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .foregroundStyle(.white)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

// MARK: - Side controls (emulator-style, shown on hover)

struct SideControls: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 4) {
            SideButton(symbol: model.caffeine ? "cup.and.saucer.fill" : "cup.and.saucer",
                       help: model.caffeine ? "Caffeine on: phone stays awake" : "Caffeine off: phone sleeps normally",
                       active: model.caffeine) { model.caffeine.toggle() }
            SideButton(symbol: "power", help: "Power  (wake / sleep)") { model.power() }
            SideButton(symbol: "speaker.wave.3.fill", help: "Volume Up  ⌥⌘↑") { model.volume(up: true) }
            SideButton(symbol: "speaker.wave.1.fill", help: "Volume Down  ⌥⌘↓") { model.volume(up: false) }
            Divider().frame(width: 22).padding(.vertical, 4)
            SideButton(symbol: "rotate.right", help: "Rotate") { model.rotate() }
            SideButton(symbol: "camera", help: "Screenshot  ⇧⌘S  (right-click for options)") { model.screenshot() }
                .contextMenu {
                    ForEach(AppModel.ScreenshotAction.allCases, id: \.self) { action in
                        Button {
                            model.screenshotAction = action
                            model.screenshot(action)
                        } label: {
                            if model.screenshotAction == action {
                                Label(action.title, systemImage: "checkmark")
                            } else {
                                Text(action.title)
                            }
                        }
                    }
                }
            Divider().frame(width: 22).padding(.vertical, 4)
            SideButton(symbol: "chevron.backward", help: "Back  ⌘[") { model.back() }
            SideButton(symbol: "circle", help: "Home  ⌘1") { model.home() }
            SideButton(symbol: "square", help: "Recent Apps  ⌘2") { model.appSwitcher() }
            SideButton(symbol: "bell", help: "Notifications  ⌘3") { model.notifications() }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }
}

private struct SideButton: View {
    let symbol: String
    let help: String
    var active = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Color(red: 0.24, green: 0.86, blue: 0.52) : .primary)
                .frame(width: 30, height: 30)
                .background(active ? Color(red: 0.24, green: 0.86, blue: 0.52).opacity(hover ? 0.28 : 0.18)
                                   : Color.primary.opacity(hover ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

// MARK: - Title bar (shown on hover, like a phone-mirroring window)

struct TitleBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            WindowDot(color: Color(red: 1, green: 0.37, blue: 0.34), symbol: "xmark") {
                NSApp.keyWindow?.performClose(nil)
            }
            WindowDot(color: Color(red: 1, green: 0.74, blue: 0.18), symbol: "minus") {
                NSApp.keyWindow?.miniaturize(nil)
            }
            Spacer(minLength: 6)
            Text(model.phase == .mirroring ? model.deviceName : "DroidMirror")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if model.phase == .mirroring {
                BarButton(symbol: "square.grid.2x2", help: "Home  ⌘1") { model.home() }
                BarButton(symbol: "square.stack", help: "Recent Apps  ⌘2") { model.appSwitcher() }
            } else {
                Color.clear.frame(width: 52, height: 1)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: model.phoneSize.width, height: 34)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))
    }
}

private struct WindowDot: View {
    let color: Color
    let symbol: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(.black.opacity(0.55))
                        .opacity(hover ? 1 : 0)
                )
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct BarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 22)
                .background(.primary.opacity(hover ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

// MARK: - Shared phone-screen chrome

private struct PhoneScreen<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.12),
                                    Color(red: 0.02, green: 0.03, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) { content }
                .padding(.horizontal, 26)
                .padding(.vertical, 40)
                .foregroundStyle(.white)
        }
        .environment(\.colorScheme, .dark)
    }
}

struct AppGlyph: View {
    var size: CGFloat = 76

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size * 1.25, height: size * 1.25) // icon art has ~10% transparent margin
    }
}

private struct PrimaryButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { ProgressView().controlSize(.small).tint(.black) }
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.white, in: Capsule())
            .foregroundStyle(.black)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

private struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Screens

struct WelcomeView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PhoneScreen {
            Spacer()
            AppGlyph()
            Text("DroidMirror")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 10)
            Text("Use your Android phone from your Mac. See its screen, hear its audio and type with your keyboard, over Wi-Fi or USB.")
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.65))
                .padding(.top, 8)
            Spacer()

            if !model.adbAvailable {
                Label("Android platform tools are missing.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.yellow)
            } else if model.phones.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Looking for phones…").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55))
                }
                .padding(.bottom, 14)
            } else {
                VStack(spacing: 8) {
                    ForEach(model.phones) { d in
                        DeviceRow(device: d, onConnect: { model.connect(d) },
                                  onWireless: { model.goWireless(d) })
                    }
                }
                .padding(.bottom, 14)
            }

            PrimaryButton(title: model.phones.isEmpty ? "Get Started" : "Add Another Phone") {
                model.beginPairing()
            }
        }
    }
}

private struct DeviceRow: View {
    let device: ADB.Device
    let onConnect: () -> Void
    let onWireless: () -> Void
    @State private var hover = false

    private var subtitle: String {
        switch device.state {
        case .unauthorized: "Tap “Allow” on your phone"
        case .offline: "Offline. Reconnect the cable"
        case .ready: device.isWireless ? "Wi-Fi" : "USB cable"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onConnect) {
                HStack(spacing: 10) {
                    Image(systemName: device.isWireless ? "wifi" : "cable.connector")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(device.isReady ? .white.opacity(0.5) : .yellow.opacity(0.85))
                    }
                    Spacer(minLength: 4)
                    if device.isReady {
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.4))
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!device.isReady)

            if device.isReady, !device.isWireless {
                Button(action: onWireless) {
                    Image(systemName: "wifi")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Switch to Wi-Fi. Unplug the cable afterwards.")
            }
        }
        .padding(10)
        .background(.white.opacity(hover ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hover = $0 }
    }
}

struct PairingView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PhoneScreen {
            Text("Add Your Phone")
                .font(.system(size: 20, weight: .bold))
            Picker("", selection: Binding(get: { model.setupMethod },
                                          set: { model.beginPairing($0) })) {
                ForEach(AppModel.SetupMethod.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.top, 12)

            Group {
                switch model.setupMethod {
                case .qr: QRSetup(model: model)
                case .code: CodeSetup(model: model)
                case .usb: USBSetup(model: model)
                }
            }
            .padding(.top, 16)

            if let err = model.setupError {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }
            Spacer(minLength: 8)
            SecondaryButton(title: "Cancel") { model.cancelPairing() }
        }
    }
}

private struct QRSetup: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let img = model.pairingCode.image(size: 340) {
                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 150, height: 150)
                    .padding(11)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 9) {
                Step(n: 1, text: "Open **Settings › Developer options › Wireless debugging** and turn it on.")
                Step(n: 2, text: "Tap **Pair device with QR code** and scan this code.")
            }
            .padding(.top, 16)
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(model.pairingStatus).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(.top, 14)
            Text("Phone and Mac must be on the same Wi-Fi. Android 11 or later.")
                .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.4))
                .multilineTextAlignment(.center)
                .padding(.top, 6)
        }
    }
}

private struct CodeSetup: View {
    @ObservedObject var model: AppModel
    @State private var pairAddress = ""
    @State private var code = ""
    @State private var directAddress = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Step(n: 1, text: "In **Wireless debugging**, tap **Pair device with pairing code**.")
            Step(n: 2, text: "Enter the IP address & port and the code it shows.")
            DarkField(placeholder: "192.168.1.20:37123", text: $pairAddress)
            DarkField(placeholder: "6-digit code", text: $code)
            PrimaryButton(title: "Pair", busy: model.busy) {
                model.pairWithCode(address: pairAddress, code: code)
            }

            Divider().overlay(.white.opacity(0.15)).padding(.vertical, 4)

            Text("Already paired, or using `adb tcpip`?")
                .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 8) {
                DarkField(placeholder: "IP address[:port]", text: $directAddress)
                Button("Connect") { model.connect(address: directAddress) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.white.opacity(0.15), in: Capsule())
            }
        }
    }
}

private struct USBSetup: View {
    @ObservedObject var model: AppModel

    private var usbDevices: [ADB.Device] { model.devices.filter { !$0.isWireless } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Step(n: 1, text: "**Settings › About phone**: tap **Build number** 7 times.")
            Step(n: 2, text: "**Developer options**: turn on **USB debugging**.")
            Step(n: 3, text: "Plug in the cable and tap **Allow** on your phone.")

            if usbDevices.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for a USB phone…").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            } else {
                ForEach(usbDevices) { d in
                    DeviceRow(device: d, onConnect: { model.connect(d) }, onWireless: { model.goWireless(d) })
                }
                .padding(.top, 6)
                Text("DroidMirror moves USB phones to Wi-Fi automatically. When it shows Wi-Fi, you can unplug the cable.")
                    .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45))
            }
        }
    }
}

private struct DarkField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.white.opacity(0.3)))
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }
}

private struct Step: View {
    let n: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 20, height: 20)
                .background(.white.opacity(0.14), in: Circle())
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ConnectingView: View {
    let name: String
    @State private var pulse = false

    var body: some View {
        PhoneScreen {
            Spacer()
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 1)
                    .frame(width: 120, height: 120)
                    .scaleEffect(pulse ? 1.25 : 0.85)
                    .opacity(pulse ? 0 : 1)
                AppGlyph(size: 64)
            }
            .onAppear {
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
            }
            Text("Connecting to \(name)…")
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 26)
            Text("Keep your phone nearby and unlocked.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.top, 4)
            Spacer()
        }
    }
}

struct FailedView: View {
    @ObservedObject var model: AppModel
    let message: String

    var body: some View {
        PhoneScreen {
            Spacer()
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white.opacity(0.8))
            Text("Unable to Connect")
                .font(.system(size: 18, weight: .bold))
                .padding(.top, 16)
            Text(message)
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.6))
                .padding(.top, 6)
            Spacer()
            PrimaryButton(title: "Try Again") { model.reconnect() }
            SecondaryButton(title: "Add a Different Phone") { model.beginPairing() }
                .padding(.top, 6)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @AppStorage("screenOff") private var screenOff = true
    @AppStorage("audio") private var audio = true
    @AppStorage("quality") private var quality = 1
    @AppStorage("autoWireless") private var autoWireless = true

    var body: some View {
        Form {
            Toggle("Turn phone screen off while mirroring", isOn: $screenOff)
            Toggle("Play phone audio on this Mac", isOn: $audio)
            Toggle("Switch USB phones to Wi-Fi automatically", isOn: $autoWireless)
            Picker("Quality", selection: $quality) {
                Text("Data Saver").tag(0)
                Text("Balanced").tag(1)
                Text("Sharpest").tag(2)
            }
            Text("Changes apply the next time you connect.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize()
    }
}

// MARK: - Window plumbing

/// Makes the hosting window transparent and borderless-looking so only the phone shows.
struct WindowConfigurator: NSViewRepresentable {
    var onClose: () -> Void = {}

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w,
                                                   queue: .main) { _ in onClose() }
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false // the phone draws its own shadow; a native one would outline the transparent padding
            // macOS 14 fallback: hide any background effect view SwiftUI inserted behind the content.
            func clear(_ v: NSView) {
                if let fx = v as? NSVisualEffectView { fx.isHidden = true }
                v.subviews.forEach(clear)
            }
            if let root = w.contentView?.superview { clear(root) }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.isMovableByWindowBackground = true
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                w.standardWindowButton(b)?.isHidden = true
            }
            w.collectionBehavior.insert(.fullScreenNone)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// SwiftUI gives hidden-title-bar windows their own opaque background; remove it so only the phone shows.
struct ClearWindowBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.containerBackground(.clear, for: .window)
        } else {
            content
        }
    }
}
