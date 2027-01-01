import AppKit
import AudioToolbox
import CoreAudio
import SidelightCore

/// Kurzform für die Eigenschaften von Core Audio.
enum AudioInfo {
    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: T, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var a = address(selector, scope), v = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    static func text(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        value(id, selector, nil as Unmanaged<CFString>?).flatMap { $0?.takeRetainedValue() as String? }
    }
    static func list(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &all) == noErr ? all : []
    }
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static var output: AudioObjectID { value(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0 }
    static var input: AudioObjectID { value(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)) ?? 0 }
    static func name(_ device: AudioObjectID) -> String { text(device, kAudioObjectPropertyName) ?? "" }
    static func transport(_ device: AudioObjectID) -> UInt32 { value(device, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0 }
    static func isRunning(_ device: AudioObjectID) -> Bool { value(device, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) == 1 }

    /// Ruft auf dem Hauptthread zurück. Gilt, solange die App läuft.
    static func listen(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ run: @escaping @MainActor () -> Void) {
        var a = address(selector)
        AudioObjectAddPropertyListenerBlock(id, &a, .main) { _, _ in MainActor.assumeIsolated { run() } }
    }
}

/// Darf MacKnife den Ton anderer Apps anfassen? Dafür gibt es keine öffentliche Abfrage. Wichtig ist sie trotzdem:
/// Ohne Erlaubnis liefert macOS nur Stille, und die App wäre stumm statt leiser.
enum AudioPermission {
    enum State { case allowed, denied, unknown }
    private static let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static var state: State {
        typealias Ask = @convention(c) (CFString, CFDictionary?) -> Int
        guard let f = library.flatMap({ dlsym($0, "TCCAccessPreflight") }) else { return .unknown }
        switch unsafeBitCast(f, to: Ask.self)(service, nil) {
        case 0: return .allowed
        case 1: return .denied
        default: return .unknown
        }
    }
    /// Zeigt die Nachfrage von macOS. Entscheiden kann nur der Benutzer.
    static func request(_ done: @escaping @MainActor (Bool) -> Void) {
        typealias Ask = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
        guard let f = library.flatMap({ dlsym($0, "TCCAccessRequest") }) else { return Task { @MainActor in done(false) }.discard() }
        unsafeBitCast(f, to: Ask.self)(service, nil) { ok in Task { @MainActor in done(ok) } }
    }
}
private extension Task { func discard() {} }

/// Leitet den Ton einer App um und gibt ihn leiser oder lauter wieder aus.
private final class VolumeTap {
    let objects: [AudioObjectID]
    let output: AudioObjectID
    private var tap = AudioObjectID(0), device = AudioObjectID(0), proc: AudioDeviceIOProcID?
    private let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private let queue = DispatchQueue(label: "macknife.mixer", qos: .userInteractive)

    /// Wird während der Wiedergabe gelesen. Ein einzelner Float ist auf ARM und Intel immer ganz oder gar nicht geschrieben.
    func set(_ volume: Float) { gain.pointee = volume }

    init?(objects: [AudioObjectID], output: AudioObjectID, volume: Float) {
        self.objects = objects; self.output = output
        gain.initialize(to: volume)
        let wanted = CATapDescription(stereoMixdownOfProcesses: objects)
        wanted.uuid = UUID()
        wanted.name = "MacKnife Mixer"
        wanted.isPrivate = true
        // Nur stumm, solange MacKnife wirklich abspielt. Stürzt es ab, ist der Ton sofort wieder normal.
        wanted.muteBehavior = .mutedWhenTapped
        guard AudioHardwareCreateProcessTap(wanted, &tap) == noErr, tap != 0, let uid = AudioInfo.text(output, kAudioDevicePropertyDeviceUID) else { close(); return nil }
        let about: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MacKnife Mixer", kAudioAggregateDeviceUIDKey: "macknife.mixer." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: wanted.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(about as CFDictionary, &device) == noErr, device != 0 else { close(); return nil }
        let gain = gain
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, output, _ in
            let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)), targets = UnsafeMutableAudioBufferListPointer(output)
            for b in targets { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            // Eingänge des Geräts (z. B. das Mikrofon eines Headsets) stehen vorne, der umgeleitete Ton zuletzt.
            guard let source = sources.last, let data = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0 else { return }
            let g = gain.pointee, from = Int(source.mNumberChannels), frames = Int(source.mDataByteSize) / 4 / from
            var channel = 0
            for b in targets {
                guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let to = Int(b.mNumberChannels), n = min(frames, Int(b.mDataByteSize) / 4 / max(1, to))
                for c in 0..<to where channel + c < 2 {
                    let pick = min(channel + c, from - 1)
                    for i in 0..<n { d[i * to + c] = max(-1, min(1, data[i * from + pick] * g)) }
                }
                channel += to
            }
        }
        guard status == noErr, let proc, AudioDeviceStart(device, proc) == noErr else { close(); return nil }
    }
    func close() {
        if device != 0 {
            if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc) }
            AudioHardwareDestroyAggregateDevice(device)
        }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        device = 0; tap = 0; proc = nil
    }
    deinit { close(); gain.deallocate() }
}

/// Lautstärke je App. Umgeleitet wird nur, was nicht auf 100 % steht.
@MainActor
final class Mixer: ObservableObject {
    struct App: Identifiable { let id: String, name: String, icon: NSImage?; var objects: [AudioObjectID], playing: Bool }
    @Published private(set) var apps: [App] = []
    @Published private(set) var volumes: [String: Float] = UserDefaults.standard.dictionary(forKey: "mixer") as? [String: Float] ?? [:]
    @Published private(set) var permission = AudioPermission.state
    @Published private(set) var note = ""
    /// Gesamtlautstärke, nil wenn das Gerät keine hat (z. B. Monitor über HDMI).
    @Published private(set) var master: Float?
    @Published private(set) var device = ""
    static let most: Float = 1.5
    private var taps: [String: VolumeTap] = [:]
    private var visible = 0
    private var timer: Timer?
    private var saving: Task<Void, Never>?

    init() {
        AudioInfo.listen(AudioInfo.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.refreshSoon() }
        AudioInfo.listen(AudioInfo.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.refreshSoon() }
        // Gemerkte Lautstärken gelten auch nach einem Neustart.
        if volumes.values.contains(where: { $0 != 1 }) { refreshSoon() }
    }
    func appear() { visible += 1; refresh(); schedule() }
    func disappear() { visible = max(0, visible - 1); schedule() }
    private func schedule() {
        timer?.invalidate(); timer = nil
        guard visible > 0 || !taps.isEmpty else { return }
        let t = Timer(timeInterval: visible > 0 ? 1.5 : 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private var waiting = false
    private func refreshSoon() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in MainActor.assumeIsolated { self?.waiting = false; self?.refresh() } }
    }

    private func refresh() {
        permission = AudioPermission.state
        var found: [String: App] = [:]
        for object in AudioInfo.list(AudioInfo.system, kAudioHardwarePropertyProcessObjectList) {
            guard let pid = AudioInfo.value(object, kAudioProcessPropertyPID, pid_t(0)), pid > 0, pid != getpid(), let owner = Self.owner(pid) else { continue }
            let id = owner.bundleIdentifier ?? "\(owner.processIdentifier)"
            let playing = AudioInfo.value(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1
            if found[id] == nil { found[id] = App(id: id, name: owner.localizedName ?? id, icon: owner.icon, objects: [], playing: false) }
            found[id]?.objects.append(object)
            if playing { found[id]?.playing = true }
        }
        // Nur was gerade spielt oder schon eingestellt ist. Sonst stünde jede App mit einem Ton-Anschluss da.
        apps = found.values.filter { $0.playing || volumes[$0.id].map { $0 != 1 } == true }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        let output = AudioInfo.output
        device = AudioInfo.name(output)
        master = AudioInfo.value(output, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float(0), kAudioDevicePropertyScopeOutput)
        apply(found, output)
    }

    private func apply(_ found: [String: App], _ output: AudioObjectID) {
        guard permission == .allowed else { taps = [:]; return }
        var keep: [String: VolumeTap] = [:]
        for (id, app) in found {
            guard let volume = volumes[id], volume != 1, app.playing || taps[id] != nil else { continue }
            let objects = app.objects.sorted()
            if let old = taps[id], old.objects == objects, old.output == output { old.set(volume); keep[id] = old; continue }
            // Erst die alte Umleitung schließen, sonst liefe die App kurz doppelt durch.
            taps[id]?.close()
            if let new = VolumeTap(objects: objects, output: output, volume: volume) { keep[id] = new; note = "" }
            else { note = L("macOS could not change the volume of \(app.name).", "macOS konnte die Lautstärke von \(app.name) nicht ändern.") }
        }
        let changed = keep.count != taps.count
        taps = keep
        if changed { schedule() }
    }

    func volume(_ app: App) -> Float { volumes[app.id] ?? 1 }
    func set(_ app: App, _ volume: Float) {
        guard permission == .allowed else { return ask() }
        // Bei 100 % einrasten: Dann läuft der Ton wieder ganz normal.
        let v = abs(volume - 1) < 0.03 ? 1 : max(0, min(Self.most, volume))
        volumes[app.id] = v == 1 ? nil : v
        if let tap = taps[app.id], v != 1 { tap.set(v) } else { refreshSoon() }
        saving?.cancel()
        saving = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { UserDefaults.standard.set(volumes, forKey: "mixer") } }
    }
    func setMaster(_ volume: Float) {
        var a = AudioInfo.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput), v = max(0, min(1, volume))
        if AudioObjectSetPropertyData(AudioInfo.output, &a, 0, nil, UInt32(MemoryLayout<Float>.size), &v) == noErr { master = v }
    }
    func resetAll() { volumes = [:]; UserDefaults.standard.removeObject(forKey: "mixer"); refresh() }
    func ask() {
        if AudioPermission.state == .denied { return SettingsModel.openPrivacy("Privacy_AudioCapture") }
        AudioPermission.request { [weak self] _ in self?.refresh() }
    }
    func stop() { taps = [:] }

    /// Der Ton eines Browsers kommt aus einem Hilfsprozess. macOS weiß, zu welcher App er gehört.
    private static func owner(_ pid: pid_t) -> NSRunningApplication? {
        typealias Ask = @convention(c) (pid_t) -> pid_t
        let owner = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Ask.self)(pid) } ?? pid
        guard let app = NSRunningApplication(processIdentifier: owner > 0 ? owner : pid) ?? NSRunningApplication(processIdentifier: pid) else { return nil }
        return app.activationPolicy == .prohibited && app.bundleURL?.pathExtension != "app" ? nil : app
    }
}
