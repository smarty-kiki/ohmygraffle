import AppKit

/// 记住主窗口最后一次的位置与尺寸（UserDefaults），下次打开窗口时恢复。
enum WindowFrameStore {
    private static let key = "OhMyGraffle.lastWindowFrame.v1"
    private static let minSize = NSSize(width: 640, height: 420)
    /// 本次进程会话是否已经把上次保存的 frame 应用到第一个窗口。
    static var didApplyThisSession = false

    static func save(frame: NSRect) {
        guard frame.width.isFinite, frame.height.isFinite, frame.width >= 100, frame.height >= 100 else { return }
        let dict: [String: Double] = [
            "x": Double(frame.origin.x),
            "y": Double(frame.origin.y),
            "w": Double(frame.width),
            "h": Double(frame.height)
        ]
        UserDefaults.standard.set(dict, forKey: key)
    }

    static func loadFrame() -> NSRect? {
        guard let dict = UserDefaults.standard.dictionary(forKey: key) else { return nil }
        func number(_ key: String) -> Double? {
            if let value = dict[key] as? Double { return value }
            if let value = dict[key] as? NSNumber { return value.doubleValue }
            if let value = dict[key] as? String { return Double(value) }
            return nil
        }
        guard let x = number("x"), let y = number("y"),
              let w = number("w"), let h = number("h") else { return nil }
        let rect = NSRect(x: x, y: y, width: max(w, minSize.width), height: max(h, minSize.height))
        return constrainedToScreen(rect)
    }

    /// 屏幕分辨率或显示器布局变化后，把保存的 frame 约束到可见范围内（避免窗口跑到屏幕外）。
    private static func constrainedToScreen(_ rect: NSRect) -> NSRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect.standardized }
        let bestScreen = screens.max { a, b in
            intersectionArea(rect, a.visibleFrame) < intersectionArea(rect, b.visibleFrame)
        } ?? NSScreen.main ?? screens[0]
        let visible = bestScreen.visibleFrame
        var r = rect.standardized
        r.size.width = max(minSize.width, min(r.width, visible.width))
        r.size.height = max(minSize.height, min(r.height, visible.height))
        if intersectionArea(r, visible) < 1 {
            r.origin.x = visible.midX - r.width / 2
            r.origin.y = visible.midY - r.height / 2
        } else {
            if r.minX < visible.minX { r.origin.x = visible.minX }
            if r.maxX > visible.maxX { r.origin.x = visible.maxX - r.width }
            if r.minY < visible.minY { r.origin.y = visible.minY }
            if r.maxY > visible.maxY { r.origin.y = visible.maxY - r.height }
        }
        return r
    }

    private static func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }
}

/// 通过 NSWindow 通知恢复 / 记录文档窗口的 frame。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var observers: [NSObjectProtocol] = []
    private var didRegisterObservers = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        registerObservers()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerObservers()
        // 窗口可能在通知注册之前就已经创建，这里补一次恢复。
        for window in NSApp.windows {
            applySavedFrameIfNeeded(to: window)
        }
    }

    private func registerObservers() {
        guard !didRegisterObservers else { return }
        didRegisterObservers = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.applySavedFrameIfNeeded(to: note.object as? NSWindow)
        })
        let saveNames: [Notification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.willCloseNotification
        ]
        for name in saveNames {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.saveFrame(of: note.object as? NSWindow)
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func isDocumentWindow(_ window: NSWindow) -> Bool {
        guard window.styleMask.contains(.titled),
              !(window is NSPanel),
              !window.isSheet,
              window.sheetParent == nil,
              !window.styleMask.contains(.fullScreen) else { return false }
        return window.frame.width >= 400 && window.frame.height >= 250
    }

    private func applySavedFrameIfNeeded(to window: NSWindow?) {
        guard let window, isDocumentWindow(window) else { return }
        guard !WindowFrameStore.didApplyThisSession else { return }
        WindowFrameStore.didApplyThisSession = true
        guard let saved = WindowFrameStore.loadFrame() else { return }
        window.setFrame(saved, display: true)
        // 部分窗口在首次显示后还会做一次初始布局，下一轮 RunLoop 再校正一次。
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.isDocumentWindow(window),
                  let saved = WindowFrameStore.loadFrame() else { return }
            if window.frame != saved {
                window.setFrame(saved, display: true)
            }
        }
    }

    private func saveFrame(of window: NSWindow?) {
        // 还没尝试恢复上次 frame 之前不要写入，避免默认窗口 frame 覆盖已保存的值。
        guard WindowFrameStore.didApplyThisSession else { return }
        guard let window, isDocumentWindow(window), !window.isMiniaturized else { return }
        WindowFrameStore.save(frame: window.frame)
    }
}
