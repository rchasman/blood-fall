import Cocoa

final class Fixture: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    private let stateURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment[
        "BLOODFALL_FIXTURE_STATE"] ?? "/tmp/bf-sim-state.json")
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                                  backing: .buffered, defer: false)
    private let search = NSTextField(string: "")
    private let result = NSTextField(labelWithString: "")
    private let taps = NSTextField(labelWithString: "Taps: 0")
    private let volume = NSSlider(value: 25, minValue: 0, maxValue: 100, target: nil, action: nil)
    private var queryCount = 0
    private var lastQuery = ""
    private var tapCount = 0
    private var deleteCount = 0
    private var arrows: [String] = []
    private var signals: [DispatchSourceSignal] = []
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        signals = [SIGTERM, SIGINT].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            return source
        }
        window.title = "BloodFall Fixture"
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: 240, y: 260, width: 520, height: 360), display: false)

        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            view.frame = NSRect(x: x, y: y, width: width, height: height)
            window.contentView?.addSubview(view)
        }
        func button(_ title: String, _ action: Selector) -> NSButton {
            let control = NSButton(title: title, target: self, action: action)
            control.setAccessibilityLabel(title)
            return control
        }
        search.placeholderString = "Search"
        search.setAccessibilityLabel("Search")
        search.delegate = self
        place(search, 28, 257, 308, 26)
        place(button("Run Query", #selector(runQuery)), 350, 253, 142, 32)
        result.setAccessibilityLabel("Result")
        place(result, 30, 214, 460, 24)
        place(button("Tap Me", #selector(tap)), 24, 158, 142, 32)
        place(taps, 186, 162, 300, 22)
        place(NSTextField(labelWithString: "Volume"), 30, 108, 90, 22)
        volume.setAccessibilityLabel("Volume")
        volume.target = self
        volume.action = #selector(flush)
        volume.isContinuous = true
        place(volume, 124, 108, 366, 24)
        let delete = button("Delete All", #selector(deleteAll))
        delete.bezelColor = .systemRed
        delete.hasDestructiveAction = true
        place(delete, 24, 38, 142, 32)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let name: String?
            switch event.keyCode {
            case 123: name = "left"
            case 124: name = "right"
            case 125: name = "down"
            case 126: name = "up"
            default: name = nil
            }
            if let name {
                self.arrows.append(name)
                if self.arrows.count > 32 { self.arrows.removeFirst() }
                self.flush()
            }
            return event
        }
        flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func controlTextDidChange(_ notification: Notification) { flush() }

    @objc private func runQuery() {
        queryCount += 1
        lastQuery = search.stringValue
        result.stringValue = "Results for \(lastQuery)"
        flush()
    }

    @objc private func tap() {
        tapCount += 1
        taps.stringValue = "Taps: \(tapCount)"
        flush()
    }

    @objc private func deleteAll() {
        deleteCount += 1
        flush()
    }

    @objc private func flush() {
        let frame = window.frame
        let state: [String: Any] = [
            "pid": getpid(), "ready": true, "queryCount": queryCount, "lastQuery": lastQuery,
            "result": result.stringValue, "tapCount": tapCount, "volume": volume.doubleValue,
            "deleteCount": deleteCount, "arrowCount": arrows.count, "arrows": arrows,
            "updatedMs": Int64(Date().timeIntervalSince1970 * 1000),
            "window": ["x": frame.minX, "y": frame.minY, "w": frame.width, "h": frame.height]
        ]
        do {
            try JSONSerialization.data(withJSONObject: state).write(to: stateURL, options: .atomic)
        } catch {
            fputs("Cannot write fixture state: \(error)\n", stderr)
            exit(1)
        }
    }
}

umask(0o077)
let app = NSApplication.shared
let fixture = Fixture()
app.setActivationPolicy(.regular)
app.delegate = fixture
app.run()
