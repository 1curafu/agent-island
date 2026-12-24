import AppKit
import Carbon.HIToolbox
import IslandCore
import Observation

/// Keys that work in every app and need no permission. While they are set, no other app gets them.
/// Has to stay for as long as the app runs.
@Observable
final class Hotkeys: NSObject {
    /// Those that work. Another app can hold one for itself.
    private(set) var active: Set<Shortcut> = []

    /// Presses made earlier (in seconds since the Mac started) but delivered late, because the app was busy.
    @ObservationIgnored var ignoresPressesBefore: TimeInterval = 0
    @ObservationIgnored private var wanted: [Shortcut] = []
    @ObservationIgnored private var registered: [UInt32: (shortcut: Shortcut, code: UInt32, key: EventHotKeyRef)] = [:]
    @ObservationIgnored private var count: UInt32 = 0
    @ObservationIgnored private var chords: [Shortcut: Chord] = [:]
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let onPress: (Shortcut) -> Void
    @ObservationIgnored private let onRelease: (Shortcut) -> Void

    private static let signature: OSType = 0x4149_534C // "AISL"

    init(onPress: @escaping (Shortcut) -> Void, onRelease: @escaping (Shortcut) -> Void) {
        self.onPress = onPress
        self.onRelease = onRelease
        super.init()
        let events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated { Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue().handle(event) }
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), nil)
        // Never active, this app would otherwise get it only when it is too late.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(renew), name: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    /// Only while they mean something: at any other time they belong to the app in front.
    func set(_ shortcuts: [Shortcut]) {
        guard shortcuts != wanted else { return }
        wanted = shortcuts
        renew()
    }

    /// ⌃⌥ and nothing else. Without a permission this can only be asked for, not observed.
    static var areModifiersDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
            == [.maskControl, .maskAlternate]
    }

    /// The whole shortcut is held right now, whatever has been reported.
    func isHeld(_ shortcut: Shortcut) -> Bool {
        Self.areModifiersDown && registered.values.contains { $0.shortcut == shortcut && Self.isDown($0.code) }
    }

    private static func isDown(_ code: UInt32) -> Bool { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(code)) }

    /// To be called every 30 ms or so while a request is open: finds presses that are no hot key to the system.
    func look() {
        let areModifiersDown = Self.areModifiersDown, now = ContinuousClock.now
        for (shortcut, code, _) in registered.values
        where chords[shortcut, default: Chord()].look(isKeyDown: Self.isDown(code), areModifiersDown: areModifiersDown, at: now) {
            onPress(shortcut)
        }
    }

    /// The letters can be on other keys now.
    @objc private func renew() {
        waiting?.cancel()
        // A key that is down stays until it is let go: its repeats would all go to the app in front, and nobody would hear
        // when it is let go.
        guard !registered.values.contains(where: { Self.isDown($0.code) }) else {
            waiting = Task {
                try? await Task.sleep(for: .milliseconds(20))
                if !Task.isCancelled { renew() }
            }
            return
        }
        registered.values.forEach { UnregisterEventHotKey($0.key) }
        registered = [:]
        for shortcut in wanted {
            guard let code = shortcut.keyCode() else { continue }
            // A new number each time, so that a late event of an old key means nothing.
            count += 1
            var key: EventHotKeyRef?
            let status = RegisterEventHotKey(
                code, UInt32(controlKey | optionKey), EventHotKeyID(signature: Self.signature, id: count), GetEventDispatcherTarget(),
                OptionBits(kEventHotKeyExclusive), &key
            )
            if status == noErr, let key { registered[count] = (shortcut, code, key) }
        }
        let active = Set(registered.values.map(\.shortcut))
        if active != self.active { self.active = active }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id
        )
        guard status == noErr, id.signature == Self.signature, let shortcut = registered[id.id]?.shortcut else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            onRelease(shortcut)
        } else if chords[shortcut, default: Chord()].press(at: .now), GetEventTime(event) >= ignoresPressesBefore {
            onPress(shortcut)
        }
        return noErr
    }
}
