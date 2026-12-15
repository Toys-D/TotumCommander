import AppKit
import Carbon.HIToolbox

/// Сочетание клавиш, которое слышно из любой программы.
///
/// Через `RegisterEventHotKey`: ему не нужно разрешение «Универсального доступа», и оно не
/// видит чужих нажатий — система зовёт программу только на её собственное сочетание.
@MainActor
final class GlobalHotKey {

    enum Failure: Error, Equatable {
        /// Сочетание уже держит другая программа или сама macOS.
        case taken
        case failed(OSStatus)
    }

    private var ref: EventHotKeyRef?
    private let id: UInt32
    private let action: () -> Void

    private final class Weak { weak var value: GlobalHotKey?; init(_ v: GlobalHotKey) { value = v } }
    private static var registered: [UInt32: Weak] = [:]
    private static var nextID: UInt32 = 1
    private static var handlerInstalled = false

    /// «FCXD» — подпись программы в номере сочетания.
    private static let signature: OSType = 0x4643_5844

    private init(id: UInt32, action: @escaping () -> Void) {
        self.id = id
        self.action = action
    }

    static func register(_ key: DrawerHotKey, action: @escaping () -> Void) -> Result<GlobalHotKey, Failure> {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        let hotKey = GlobalHotKey(id: id, action: action)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key.keyCode), key.carbonModifiers,
                                         EventHotKeyID(signature: signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            return .failure(status == OSStatus(eventHotKeyExistsErr) ? .taken : .failed(status))
        }
        hotKey.ref = ref
        registered[id] = Weak(hotKey)
        return .success(hotKey)
    }

    /// Отпустить сочетание. Без этого оно оставалось бы занятым до выхода из программы.
    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.registered[id] = nil
    }

    private static func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, hotKeyID.signature == GlobalHotKey.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = hotKeyID.id
            DispatchQueue.main.async {
                MainActor.assumeIsolated { GlobalHotKey.registered[id]?.value?.action() }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
