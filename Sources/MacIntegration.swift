import AppKit
import Carbon.HIToolbox
import ApplicationServices

@MainActor
final class Hotkey {
    var shortcut: Shortcut = .fn {
        didSet { if oldValue != shortcut { reset() } }
    }
    var onAction: (HoldState.Action) -> Void = { _ in }
    var onPaste: () -> Void = {}
    private var pastePressed = false
    var cancellable = false
    private var state = HoldState()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var watch: Timer?
    private var flag: CGEventFlags {
        switch shortcut {
        case .fn: .maskSecondaryFn
        case .control: .maskControl
        case .command: .maskCommand
        case .option: .maskAlternate
        case .shift: .maskShift
        default: []
        }
    }

    func install() -> Bool {
        if let port, CFMachPortIsValid(port) {
            if !CGEvent.tapIsEnabled(tap: port) { CGEvent.tapEnable(tap: port, enable: true) }
            return CGEvent.tapIsEnabled(tap: port)
        }
        let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            let consume = MainActor.assumeIsolated { owner.handle(type, event) }
            return consume ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        port = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func uninstall() {
        reset()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
    }

    private func emit(_ action: HoldState.Action) {
        guard action != .none else { return }
        // Never start a microphone, send a request or query AX inside the tap callback.
        DispatchQueue.main.async { [weak self] in self?.onAction(action) }
    }

    func reset() {
        emit(state.interrupt())
        state = HoldState()
        pastePressed = false
        watch?.invalidate()
        watch = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reset()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        if code == kVK_ANSI_V {
            if type == .keyUp && pastePressed {
                pastePressed = false
                return true
            }
            let modifiers = flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate, .maskSecondaryFn])
            if type == .keyDown && modifiers == [.maskControl, .maskAlternate] {
                emit(state.interrupt())
                if !pastePressed && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    pastePressed = true
                    DispatchQueue.main.async { [weak self] in self?.onPaste() }
                }
                return true
            }
        }
        if code == shortcut.code && (shortcut.modifier ? type == .flagsChanged : type != .flagsChanged) {
            let down = shortcut.modifier ? flags.contains(flag) : type == .keyDown
            let other = flags.intersection([.maskControl, .maskShift, .maskAlternate, .maskCommand])
                .subtracting(flag)
            let wasActive = state.active
            let action = state.trigger(down: down, otherModifiers: !other.isEmpty)
            emit(action)
            if action == .start {
                watch?.invalidate()
                watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkRelease() }
                }
            } else if !down {
                watch?.invalidate()
                watch = nil
            }
            // Keep the modifier available for normal keyboard shortcuts.
            return !shortcut.modifier && (wasActive || state.active)
        }
        if type == .keyDown && code == kVK_Escape && (state.active || cancellable) {
            _ = state.interrupt()
            emit(.cancel)
            return true
        }
        if state.active && (type == .keyDown || type == .flagsChanged) { emit(state.interrupt()) }
        return false
    }

    private func checkRelease() {
        guard state.held else { return }
        let stillDown = shortcut.modifier
            ? CGEventSource.flagsState(.combinedSessionState).contains(flag)
            : CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(shortcut.code))
        if !stillDown {
            watch?.invalidate()
            watch = nil
            emit(state.trigger(down: false))
        }
    }
}

@MainActor
struct PasteTarget {
    private let pid: pid_t
    private let element: AXUIElement?
    private let window: AXUIElement?

    private static func attribute(_ key: String, of target: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func child(_ key: String, of parent: AXUIElement) -> AXUIElement? {
        guard let result = attribute(key, of: parent), CFGetTypeID(result) == AXUIElementGetTypeID()
        else { return nil }
        return (result as! AXUIElement)
    }

    init?() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !IsSecureEventInputEnabled() else { return nil }
        pid = app.processIdentifier
        let target = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(target, 0.15)
        window = Self.child(kAXFocusedWindowAttribute, of: target)
        element = Self.child(kAXFocusedUIElementAttribute, of: target)
        if let element,
           Self.attribute(kAXSubroleAttribute, of: element) as? String == kAXSecureTextFieldSubrole {
            return nil
        }
    }

    private var matches: Bool {
        guard let now = PasteTarget(), now.pid == pid else { return false }
        if let element, now.element != element { return false }
        if let window, now.window != window { return false }
        return true
    }

    // Some editors expose no AX text range. Command-V also works in those editors.
    func paste(_ text: String) -> Bool {
        guard AXIsProcessTrusted(), matches,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        let board = NSPasteboard.general
        Clipboard.restore()
        let before = board.changeCount
        let oldItems = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        guard board.changeCount == before, matches else { return false }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        board.clearContents()
        guard board.writeObjects([item]) else {
            if !oldItems.isEmpty { board.writeObjects(oldItems) }
            return false
        }
        Clipboard.pending = (board.changeCount, oldItems)
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        let change = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            if Clipboard.pending?.0 == change { Clipboard.restore() }
        }
        return true
    }
}

@MainActor
enum Clipboard {
    static var pending: (Int, [NSPasteboardItem])?

    static func restore() {
        guard let (version, items) = pending else { return }
        pending = nil
        let board = NSPasteboard.general
        guard board.changeCount == version else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }

    static func copy(_ text: String) {
        pending = nil
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
