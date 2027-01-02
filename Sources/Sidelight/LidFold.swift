import AppKit
import IOKit.hid
import MetalKit
import ScreenCaptureKit
import SidelightCore
import SwiftUI

/// Liest den Winkel des Deckels. Ältere MacBooks und Macs ohne Deckel haben den Sensor nicht.
final class LidSensor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.sidelight.lid", qos: .userInteractive)
    private var manager: IOHIDManager?, device: IOHIDDevice?, timer: DispatchSourceTimer?, last = -1.0, moved = 0.0, quick = false
    var onAngle: @MainActor @Sendable (Double) -> Void = { _ in }

    static func find() -> (IOHIDManager, IOHIDDevice)? {
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, ["VendorID": 0x05AC, "PrimaryUsagePage": 0x20, "PrimaryUsage": 0x8A] as CFDictionary)
        for d in (IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice>) ?? [] where IOHIDDeviceOpen(d, 0) == kIOReturnSuccess {
            if read(d) != nil { return (m, d) }
            IOHIDDeviceClose(d, 0)
        }
        return nil
    }
    private static func read(_ d: IOHIDDevice) -> Double? {
        var b = [UInt8](repeating: 0, count: 8), n = CFIndex(8)
        guard IOHIDDeviceGetReport(d, kIOHIDReportTypeFeature, 1, &b, &n) == kIOReturnSuccess, n >= 3 else { return nil }
        let a = Int(b[2]) << 8 | Int(b[1])
        return (0...360).contains(a) ? Double(a) : nil
    }
    func start() { queue.async { [self] in guard timer == nil else { return }; last = -1; run(quick: false) } }
    func stop() { queue.async { [self] in timer?.cancel(); timer = nil; device.map { _ = IOHIDDeviceClose($0, 0) }; device = nil; manager = nil } }
    private func run(quick: Bool) {
        timer?.cancel(); self.quick = quick
        let t = DispatchSource.makeTimerSource(queue: queue)
        // Steht der Deckel still, reicht ab und zu nachsehen.
        t.schedule(deadline: .now(), repeating: quick ? 1.0 / 60 : 0.1, leeway: .milliseconds(quick ? 1 : 20))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t; t.resume()
    }
    private func tick() {
        if device == nil { guard let (m, d) = Self.find() else { return }; manager = m; device = d }
        guard let d = device else { return }
        guard let a = Self.read(d) else { IOHIDDeviceClose(d, 0); device = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        if abs(a - last) >= 1 { last = a; moved = now; let call = onAngle; DispatchQueue.main.async { MainActor.assumeIsolated { call(a) } } }
        let want = now - moved < 1.5
        if want != quick { run(quick: want) }
    }
}

@MainActor
final class LidModel: ObservableObject {
    private static let d = UserDefaults.standard
    private static func number(_ k: String, _ v: Double) -> Double { d.object(forKey: k) as? Double ?? v }
    @Published var on = d.bool(forKey: "lidOn") { didSet { Self.d.set(on, forKey: "lidOn"); onChange() } }
    @Published var style = LidStyle(rawValue: d.string(forKey: "lidStyle") ?? "") ?? .glass { didSet { Self.d.set(style.rawValue, forKey: "lidStyle") } }
    @Published var start = number("lidStart", 75) { didSet { Self.d.set(start, forKey: "lidStart"); onChange() } }
    @Published var depth = number("lidDepth", 1) { didSet { Self.d.set(depth, forKey: "lidDepth") } }
    @Published var blur = number("lidBlur", 0.6) { didSet { Self.d.set(blur, forKey: "lidBlur") } }
    @Published var dark = number("lidDark", 0.5) { didSet { Self.d.set(dark, forKey: "lidDark") } }
    @Published var soft = number("lidSoft", 0.4) { didSet { Self.d.set(soft, forKey: "lidSoft") } }
    @Published var color = d.string(forKey: "lidColor") ?? "000000" { didSet { Self.d.set(color, forKey: "lidColor") } }
    /// Nach dem Aufklappen sieht man zuerst den Sperrbildschirm. Die Animation kommt deshalb nach dem Entsperren.
    @Published var unlock = d.object(forKey: "lidUnlock") as? Bool ?? true { didSet { Self.d.set(unlock, forKey: "lidUnlock") } }
    @Published var angle: Double?
    @Published var hasSensor = true
    var onChange: () -> Void = {}, play: () -> Void = {}, probe: (Double?) -> Void = { _ in }, watching: (Bool) -> Void = { _ in }
    var background: NSColor { NSColor(hex: color) ?? .black }
    func reset() { style = .glass; start = 75; depth = 1; blur = 0.6; dark = 0.5; soft = 0.4; color = "000000"; unlock = true }
}

/// Der Schreibtisch kippt, verschwimmt und wird dunkel, während sich der Deckel schließt, und kommt beim Öffnen zurück.
@MainActor
final class LidFold: NSObject {
    let m = LidModel()
    var onEvent: (LogText) -> Void = { _ in }
    var paused = false { didSet { if paused != oldValue { apply() } } }
    private let sensor = LidSensor()
    private var plan = LidPlan(start: 75), locked = false, watching = false, reading = false
    private var stage: LidStage?, opening: Task<Void, Never>?, idle: Task<Void, Never>?, script: [(time: Double, angle: Double)]?, scriptStart = 0.0, held: Double?
    private var glide = Glide(180), builtin = true

    override init() {
        super.init()
        m.onChange = { [weak self] in self?.apply() }
        m.watching = { [weak self] in self?.watching = $0; if !$0 { self?.held = nil }; self?.apply() }
        m.play = { [weak self] in self?.demo() }
        m.probe = { [weak self] in self?.hold($0) }
        sensor.onAngle = { [weak self] in self?.take($0) }
        locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        let all = DistributedNotificationCenter.default()
        all.addObserver(self, selector: #selector(lock), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        all.addObserver(self, selector: #selector(unlock), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(slept), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screens), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func lock() { locked = true; apply() }
    @objc private func unlock() {
        locked = false; apply(); back()
    }
    @objc private func slept() { close() }
    @objc private func woke() { Task { try? await Task.sleep(for: .milliseconds(600)); if !locked { back() } } }
    private func back() {
        // Nur wenn der Deckel vorher wirklich zu war, nicht nach jedem Sperren.
        // Der Schreibtisch ist da schon zu sehen. Ganz von Schwarz aus gäbe es einen harten Sprung.
        guard m.on, m.unlock, !paused, !locked, script == nil, plan.opened(at: ProcessInfo.processInfo.systemUptime) else { return }
        plan.forget()
        run([(0, 38), (0.12, 38), (0.95, 180)])
    }
    /// Mit externem Monitor schläft der Mac beim Zuklappen nicht, nur der eingebaute Bildschirm geht aus und kommt beim Öffnen wieder.
    @objc private func screens() {
        let now = NSScreen.screens.contains { CGDisplayIsBuiltin($0.displayID) != 0 }, came = now && !builtin
        builtin = now
        guard came || !now || stage?.fits == false else { return }
        close()
        if came { Task { try? await Task.sleep(for: .milliseconds(400)); back() } }
    }

    private var live: Bool { m.on && !paused && !locked }
    func apply() {
        plan.start = m.start
        if paused || locked { close() }
        let want = (m.on || watching)
        if want != reading { reading = want; if want { sensor.start() } else { sensor.stop(); m.angle = nil; close() } }
        if watching { m.hasSensor = LidSensor.find().map { IOHIDDeviceClose($0.1, 0); return true } ?? false }
        if !live, script == nil, held == nil { close() }
    }
    func stop() { close(); sensor.stop() }

    private func take(_ a: Double) {
        if watching { m.angle = a }
        plan.read(a, at: ProcessInfo.processInfo.systemUptime)
        if live, plan.near(at: ProcessInfo.processInfo.systemUptime) { open() }
    }
    /// Der Regler in den Einstellungen.
    private func hold(_ a: Double?) { held = a; if a != nil, !paused, !locked { open() } }
    private func demo() { run([(0, 180), (0.1, plan.start), (1.1, LidPlan.end + 8), (1.6, LidPlan.end + 8), (2.6, 180)]) }
    private func run(_ s: [(time: Double, angle: Double)]) {
        guard !paused, !locked else { return }
        script = s; scriptStart = 0; glide = Glide(s[0].angle); open()
    }

    private func open() {
        idle?.cancel(); idle = nil
        guard stage == nil, opening == nil, TCCPreflight.screen else { return }
        opening = Task {
            defer { opening = nil }
            guard let s = NSScreen.screens.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }), let new = LidStage(s) else { return }
            new.frame = { [weak self] in self?.frame($0) ?? nil }
            guard await new.start(), !paused, !locked else { new.close(); return }
            stage = new
            onEvent("shown")
        }
    }
    private func close() {
        script = nil; held = nil; idle?.cancel(); idle = nil
        stage?.close(); stage = nil
        glide = Glide(180)
    }
    /// Für jedes Bild: wie stark gerade gekippt ist. nil: nichts zu sehen.
    private func frame(_ dt: Double) -> LidStage.Look? {
        let now = ProcessInfo.processInfo.systemUptime, flat = plan.start, pace = 26 - m.soft * 20
        var goal = flat
        if let s = script {
            if scriptStart == 0 { scriptStart = now }
            let t = now - scriptStart
            if t > s.last!.time + 0.6 { script = nil } else if let i = s.lastIndex(where: { $0.time <= t }) {
                let a = s[i], b = s[min(i + 1, s.count - 1)], f = b.time > a.time ? min(1, (t - a.time) / (b.time - a.time)) : 1
                goal = min(flat, a.angle + (b.angle - a.angle) * f * f * (3 - 2 * f))
            }
        } else if let held { goal = min(flat, held) } else if live, plan.wants(at: now) { goal = plan.angle }
        // Ging der Deckel gerade auf, fängt es dort an, wo er steht.
        if glide.value > flat { glide = Glide(goal < LidPlan.shut ? goal : flat) }
        glide.step(goal, pace: pace, dt)
        let amount = plan.amount(glide.value)
        if goal >= flat, glide.rests(at: flat, 0.05) {
            if script == nil, held == nil, !(live && plan.near(at: now)), idle == nil { idle = Task { try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { close() } } }
            return nil
        }
        idle?.cancel(); idle = nil
        return .init(style: m.style, angle: glide.value, start: flat, amount: amount, depth: m.depth, blur: m.blur, dark: m.dark, color: m.background)
    }
    #if TESTLAUF
    func fake(_ a: Double) { take(a) }
    func hush() { sensor.stop() }
    func unlocked() { back() }
    var state: String { "offen \(stage != nil) sichtbar \(stage?.visible == true) Winkel \(Int(glide.value)) Bilder \(stage?.captured ?? 0) gezeichnet \(stage?.drawn ?? 0)" }
    #endif
}

enum TCCPreflight { static var screen: Bool { CGPreflightScreenCaptureAccess() } }
extension NSScreen { var displayID: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 } }

/// Ein durchklickbares Fenster über dem eingebauten Bildschirm. Es zeichnet das laufende Bild darunter gekippt.
@MainActor
final class LidStage: NSObject, MTKViewDelegate {
    struct Look { var style: LidStyle, angle, start, amount, depth, blur, dark: Double, color: NSColor }
    private struct Params { var a: SIMD4<Float>, b: SIMD4<Float>, color: SIMD4<Float>, size: SIMD4<Float> }
    var frame: (Double) -> Look? = { _ in nil }
    private let window: NSWindow, view: MTKView, queue: MTLCommandQueue, pipe: MTLRenderPipelineState, screen: NSScreen, feed: Feed
    private var stream: SCStream?, picture: MTLTexture?, before = 0.0, shown = false, closed = false
    private(set) var drawn = 0
    var fits: Bool { NSScreen.screens.contains { $0.displayID == screen.displayID && $0.frame == window.frame } }
    var visible: Bool { window.isVisible && window.alphaValue > 0 && shown }
    var captured: Int { feed.count }

    private final class Feed: NSObject, SCStreamOutput, @unchecked Sendable {
        private let lock = NSLock(), cache: CVMetalTextureCache
        private var newest: (CVMetalTexture, CVPixelBuffer)?
        private(set) var count = 0
        init(_ c: CVMetalTextureCache) { cache = c }
        func stream(_ stream: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen, let p = b.imageBuffer else { return }
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, p, nil, .bgra8Unorm, CVPixelBufferGetWidth(p), CVPixelBufferGetHeight(p), 0, &t)
            if let t { lock.withLock { newest = (t, p); count += 1 } }
        }
        func take() -> (CVMetalTexture, CVPixelBuffer)? { lock.withLock { let n = newest; newest = nil; return n } }
    }

    /// Einmal übersetzen, danach ist es sofort da.
    private static let kit: (MTLDevice, MTLRenderPipelineState)? = {
        guard let d = MTLCreateSystemDefaultDevice(), let lib = try? d.makeLibrary(source: shader, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "corner"); p.fragmentFunction = lib.makeFunction(name: "tilt")
        p.colorAttachments[0].pixelFormat = .bgra8Unorm
        return (try? d.makeRenderPipelineState(descriptor: p)).map { (d, $0) }
    }()

    init?(_ s: NSScreen) {
        var cache: CVMetalTextureCache?
        guard let (d, p) = Self.kit, let q = d.makeCommandQueue(), CVMetalTextureCacheCreate(nil, nil, d, nil, &cache) == kCVReturnSuccess, let cache else { return nil }
        screen = s; queue = q; pipe = p; feed = Feed(cache)
        window = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
        view = MTKView(frame: NSRect(origin: .zero, size: s.frame.size), device: d)
        super.init()
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.alphaValue = 0
        view.colorPixelFormat = .bgra8Unorm; view.framebufferOnly = true
        view.preferredFramesPerSecond = max(60, s.maximumFramesPerSecond)
        view.layer?.isOpaque = true
        (view.layer as? CAMetalLayer)?.colorspace = s.colorSpace?.cgColorSpace
        view.delegate = self
        window.contentView = view
        window.setFrame(s.frame, display: false)
    }
    func start() async -> Bool {
        window.orderFrontRegardless()
        guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), !closed,
              let display = all.displays.first(where: { $0.displayID == screen.displayID }) else { return false }
        let own = all.windows.filter { $0.windowID == CGWindowID(window.windowNumber) }
        // Ohne diesen Ausschluss filmte sich die Animation selbst.
        guard !own.isEmpty else { return false }
        let c = SCStreamConfiguration()
        c.width = Int(screen.frame.width * screen.backingScaleFactor); c.height = Int(screen.frame.height * screen.backingScaleFactor)
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.showsCursor = false; c.queueDepth = 4
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        if let name = screen.colorSpace?.cgColorSpace?.name { c.colorSpaceName = name }
        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: own), configuration: c, delegate: nil)
        guard (try? s.addStreamOutput(feed, type: .screen, sampleHandlerQueue: DispatchQueue(label: "local.sidelight.lid.picture"))) != nil, (try? await s.startCapture()) != nil else { return false }
        if closed { try? await s.stopCapture(); return false }
        stream = s
        return true
    }
    func close() {
        closed = true
        view.isPaused = true; view.delegate = nil
        window.orderOut(nil)
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        let now = CACurrentMediaTime(), dt = before == 0 ? 1.0 / 60 : min(0.1, now - before)
        before = now
        guard !closed, picture != nil || feed.count > 0 else { return }
        let look = frame(dt)
        guard let look else { if shown { shown = false; window.alphaValue = 0 }; return }
        guard let b = queue.makeCommandBuffer() else { return }
        let new = feed.take()
        if let new, let t = CVMetalTextureGetTexture(new.0) {
            if picture?.width != t.width || picture?.height != t.height {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: t.width, height: t.height, mipmapped: true)
                d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private
                picture = view.device?.makeTexture(descriptor: d)
            }
            if let picture, let blit = b.makeBlitCommandEncoder() {
                blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: picture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
                blit.generateMipmaps(for: picture); blit.endEncoding()
            }
            // Das Bild gehört macOS und darf erst zurück, wenn die Grafikkarte fertig ist.
            b.addCompletedHandler { _ in withExtendedLifetime(new) {} }
        }
        guard let picture, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let e = b.makeRenderCommandEncoder(descriptor: pass) else { b.commit(); return }
        var p = Self.params(look, picture)
        e.setRenderPipelineState(pipe); e.setFragmentTexture(picture, index: 0)
        e.setFragmentBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding()
        b.present(drawable); b.commit()
        drawn += 1
        if !shown { shown = true; b.addedFirst { [weak self] in guard let self, shown, !closed else { return }; NSAnimationContext.runAnimationGroup { $0.duration = 0.1; self.window.animator().alphaValue = 1 } } }
    }
    private static func params(_ l: Look, _ t: MTLTexture) -> Params {
        let c = l.color.usingColorSpace(.sRGB) ?? .black, r = Double.pi / 180
        // Die Tiefe schwächt nur die Neigung, nicht Unschärfe und Dunkelheit.
        return Params(a: SIMD4(l.style == .glass ? 0 : 1, Float((l.start - (l.start - l.angle) * l.depth) * r), Float(l.start * r), Float(l.amount)),
                      b: SIMD4(Float(l.blur), Float(l.dark), Float(l.depth), Float((l.start - l.angle) * r)),
                      color: SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1),
                      size: SIMD4(Float(t.width), Float(t.height), Float(t.width) / Float(t.height), Float(t.mipmapLevelCount)))
    }
    #if TESTLAUF
    /// Ein einzelnes Bild aus einer Vorlage, ohne Fenster.
    static func still(_ image: CGImage, _ look: Look) -> CGImage? {
        guard let (d, pipe) = kit, let q = d.makeCommandQueue(), let b = q.makeCommandBuffer() else { return nil }
        guard let t = try? MTKTextureLoader(device: d).newTexture(cgImage: image, options: [.generateMipmaps: true, .allocateMipmaps: true, .SRGB: false]) else { return nil }
        let o = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: image.width, height: image.height, mipmapped: false)
        o.usage = [.renderTarget, .shaderRead]; o.storageMode = .shared
        guard let out = d.makeTexture(descriptor: o) else { return nil }
        let pass = MTLRenderPassDescriptor(); pass.colorAttachments[0].texture = out; pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        var p = params(look, t)
        guard let e = b.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        e.setRenderPipelineState(pipe); e.setFragmentTexture(t, index: 0); e.setFragmentBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding(); b.commit(); b.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: out.width * out.height * 4)
        out.getBytes(&bytes, bytesPerRow: out.width * 4, from: MTLRegionMake2D(0, 0, out.width, out.height), mipmapLevel: 0)
        return CGDataProvider(data: Data(bytes) as CFData).flatMap { CGImage(width: out.width, height: out.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: out.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent) }
    }
    #endif

    /// Wird beim ersten Mal auf dem Mac übersetzt, deshalb als Text.
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Params { float4 a; float4 b; float4 color; float4 size; };
    struct Out { float4 at [[position]]; float2 uv; };
    vertex Out corner(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        Out o; o.at = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o;
    }
    // Mehrere Proben auf einer Spirale in einer passend verkleinerten Stufe: weich und trotzdem schnell.
    static float3 soft(texture2d<float> t, float2 uv, float r, float2 size) {
        constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
        if (r < 0.5) return t.sample(s, uv, level(0)).rgb;
        float lod = max(0.0, log2(r / 3.0)); float3 sum = 0; float all = 0;
        for (int i = 0; i < 24; i++) {
            float q = sqrt((i + 0.5) / 24.0), w = exp(-2.0 * q * q), a = i * 2.39996;
            sum += t.sample(s, uv + float2(cos(a), sin(a)) * q * r / size, level(lod)).rgb * w; all += w;
        }
        return sum / all;
    }
    fragment float4 tilt(Out in [[stage_in]], constant Params &p [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
        float aspect = p.size.z, h = 1 - in.uv.y, x = (in.uv.x - 0.5) * aspect, amount = p.a.w;
        float2 uv; float gap, shade = 0;
        if (p.a.x < 0.5) {
            // Glas: Der Schreibtisch bleibt stehen, wo er war. Nur die Scheibe kippt nach vorn, unten hängt sie am Scharnier.
            float2 d0 = float2(cos(p.a.z), sin(p.a.z)), n0 = float2(d0.y, -d0.x), eye = d0 * 0.5 + n0 * 3.0;
            float2 dir = h * float2(cos(p.a.y), sin(p.a.y)) - eye;
            float u = -dot(eye, n0) / dot(dir, n0), s = dot(eye + dir * u, d0);
            uv = float2(x * u / aspect + 0.5, 1 - s);
            gap = h * sin(min(p.b.w, 1.5)) * 1.1;
            shade = gap;
        } else {
            // Falte: Das Bild knickt in der Mitte nach hinten ein.
            float phi = amount * 1.3 * p.b.z, c = 0.5 * cos(phi), d = 0.5 * sin(phi), q = abs(h - 0.5), eye = 2.2;
            float u = (eye + d) / (eye + d * q / c), f = q * u / c;
            uv = float2(x * u / aspect + 0.5, 0.5 - sign(h - 0.5) * 0.5 * f);
            gap = amount * (0.25 + 0.75 * (1 - min(f, 1.0)));
            shade = amount * (h > 0.5 ? 0.55 : 0.9) * (1 - 0.35 * min(f, 1.0)) + 0.5 * amount * exp(-q * 60);
        }
        float r = p.b.x * gap * 0.075 * p.size.y;
        float3 c = soft(t, uv, r, p.size.xy);
        // Weicher Rand, wo der Schreibtisch aufhört.
        float2 edge = (0.5 - abs(uv - 0.5)) * p.size.xy; float w = 1.0 + r * 0.7;
        float inside = amount <= 0 ? 1 : smoothstep(-w, w * 0.2, min(edge.x, edge.y));
        c *= 1 - clamp(p.b.y * 1.5 * shade, 0.0, 1.0);
        c = mix(p.color.rgb, c, inside);
        // Ganz am Ende bleibt nur der Hintergrund.
        c = mix(c, p.color.rgb, smoothstep(0.8, 1.0, amount));
        return float4(c, 1);
    }
    """
}
private extension MTLCommandBuffer {
    /// Erst zeigen, wenn wirklich etwas gezeichnet ist, sonst blitzt ein leeres Fenster auf.
    func addedFirst(_ run: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { MainActor.assumeIsolated { run() } } }
}

struct LidSettings: View {
    @ObservedObject var m: LidModel
    let screen: Bool
    var body: some View {
        Section {
            Toggle(L("Animate when the lid closes and opens", "Animation beim Zu- und Aufklappen"), isOn: $m.on)
            Text(L("Like on a folding iPhone: the desktop tilts, blurs and fades while you close the MacBook, and comes back as you open it. It follows the real angle of the lid.",
                   "Wie bei einem Falt-iPhone: Der Schreibtisch kippt, verschwimmt und wird dunkel, während du das MacBook zuklappst, und kommt beim Öffnen zurück. Das folgt dem echten Winkel des Deckels.")).small()
            if !m.hasSensor { Text(L("This Mac reports no lid angle. You can only watch the animation with the button.", "Dieser Mac meldet keinen Deckelwinkel. Die Animation lässt sich nur mit dem Knopf ansehen.")).font(.caption).foregroundStyle(.orange) }
            if !screen { Text(L("Needs Screen Recording: see Permissions.", "Braucht die Bildschirmaufnahme: siehe Berechtigungen.")).font(.caption).foregroundStyle(.orange) }
        }
        Section {
            row(L("Animation starts at", "Animation startet ab"), $m.start, LidPlan.starts, "\(Int(m.start.rounded()))°", show: false)
            if let a = m.angle { LabeledContent(L("Lid right now", "Deckel gerade"), value: "\(Int(a))°").monospacedDigit() }
            Text(L("The larger the number, the earlier it starts while you close the lid.", "Je größer die Zahl, desto früher beginnt sie beim Zuklappen.")).small()
        }
        Section(L("Try it", "Ausprobieren")) {
            LabeledContent(L("On the built-in display", "Auf dem eingebauten Bildschirm")) { Button(L("Play", "Abspielen"), action: m.play).disabled(!screen) }
        }
        Section {
            Picker(L("Style", "Stil"), selection: $m.style) { ForEach(LidStyle.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            row(L("Depth", "Tiefe"), $m.depth, 0...1, percent(m.depth))
            row(L("Blur", "Unschärfe"), $m.blur, 0...1, percent(m.blur))
            row(L("Darkness", "Dunkelheit"), $m.dark, 0...1, percent(m.dark))
            row(L("Smoothness", "Weichheit"), $m.soft, 0...1, percent(m.soft))
            ColorPicker(L("Background", "Hintergrund"), selection: Binding(get: { Color(nsColor: m.background) }, set: { m.color = NSColor($0).hex ?? "000000" }), supportsOpacity: false)
            Toggle(L("Also after opening and unlocking", "Auch nach dem Aufklappen und Entsperren"), isOn: $m.unlock)
            Button(L("Reset", "Zurücksetzen")) { m.reset() }
        } header: { Text(L("Look", "Aussehen")) } footer: {
            Text(L("If the lid rests half open, the picture returns to normal after two seconds. The lock screen and external monitors stay as they are. While the animation runs, macOS shows that the screen is being recorded: the picture is only redrawn, never stored or sent.",
                   "Bleibt der Deckel halb offen stehen, ist das Bild nach zwei Sekunden wieder normal. Sperrbildschirm und externe Monitore bleiben, wie sie sind. Während der Animation zeigt macOS an, dass der Bildschirm aufgenommen wird: Das Bild wird nur neu gezeichnet, nie gespeichert oder verschickt.")).small()
        }
        .onAppear { m.watching(true) }.onDisappear { m.watching(false) }
    }
    private var onBuiltin: Bool {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }.map { CGDisplayIsBuiltin($0.displayID) != 0 } ?? true
    }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }
    private func row(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ text: String, show: Bool = true) -> some View {
        // Beim Ziehen zeigt der eingebaute Bildschirm gleich, wie es aussieht. Nicht, wenn der Regler selbst dort liegt: Er wäre verdeckt.
        LabeledContent(t) { HStack { Slider(value: v, in: r) { if show, screen { m.probe($0 && !onBuiltin ? LidPlan(start: m.start).half : nil) } }.frame(width: 220).labelsHidden().accessibilityLabel(t); Text(text).monospacedDigit().frame(width: 52, alignment: .trailing) } }
    }
}
