import AppKit
import ScreenCaptureKit

/// Shown under the "Meeting detected" pop-up when the capture mode is Audio + Screen:
/// a thumbnail of the window that will be recorded and a "Change window" menu.
/// The window shown here is the one recording uses (see `selectedWindowID`).
@MainActor
final class MeetingWindowPreviewView: NSView {
    static let height: CGFloat = 104

    /// The window to record; nil until candidates load or when none was found.
    private(set) var selectedWindowID: CGWindowID?
    var onSelectionChanged: ((CGWindowID?) -> Void)?

    private let imageView = NSImageView()
    private let headingLabel = NSTextField(labelWithString: "Will record")
    private let windowLabel = NSTextField(wrappingLabelWithString: "Finding the meeting window…")
    private let changeButton = NSButton(title: "Change window ▾", target: nil, action: nil)
    private var candidates: [SCWindow] = []
    private var meetingBundleIDs: [String] = []
    private var thumbnailTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 0.97).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 4
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        imageView.setAccessibilityLabel("Preview of the window to record")
        addSubview(imageView)

        headingLabel.font = AppFonts.font(size: 11, weight: .semibold)
        headingLabel.textColor = NSColor.white.withAlphaComponent(0.55)
        addSubview(headingLabel)

        windowLabel.font = AppFonts.font(size: 11)
        windowLabel.textColor = .white
        windowLabel.maximumNumberOfLines = 2
        windowLabel.lineBreakMode = .byWordWrapping
        windowLabel.cell?.truncatesLastVisibleLine = true
        addSubview(windowLabel)

        changeButton.font = AppFonts.font(size: 11, weight: .medium)
        changeButton.isBordered = false
        changeButton.wantsLayer = true
        changeButton.layer?.cornerRadius = 5
        changeButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        changeButton.contentTintColor = .white
        changeButton.attributedTitle = NSAttributedString(
            string: changeButton.title,
            attributes: [.foregroundColor: NSColor.white, .font: AppFonts.font(size: 11, weight: .medium)]
        )
        changeButton.target = self
        changeButton.action = #selector(showWindowMenu(_:))
        changeButton.isEnabled = false
        addSubview(changeButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        thumbnailTask?.cancel()
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 10
        let imageSize = NSSize(width: 148, height: bounds.height - inset * 2)
        imageView.frame = NSRect(x: inset, y: inset, width: imageSize.width, height: imageSize.height)
        let textX = imageView.frame.maxX + 10
        let textWidth = max(bounds.width - textX - inset, 40)
        headingLabel.frame = NSRect(x: textX, y: bounds.height - inset - 15, width: textWidth, height: 15)
        windowLabel.frame = NSRect(x: textX, y: headingLabel.frame.minY - 32, width: textWidth, height: 30)
        changeButton.frame = NSRect(x: textX, y: inset, width: min(textWidth, 118), height: 22)
    }

    /// Finds the windows that can be recorded and preselects the meeting window, using
    /// the same choice as automatic recording. Never prompts for Screen Recording.
    func load(meetingBundleIDs: [String], expectedTitle: String?) {
        self.meetingBundleIDs = meetingBundleIDs
        guard CGPreflightScreenCaptureAccess() else {
            windowLabel.stringValue = "Allow Screen Recording in System Settings to preview the window."
            return
        }
        Task { [weak self] in
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            else {
                self?.windowLabel.stringValue = "Couldn't list windows. The meeting window will be chosen when recording starts."
                return
            }
            self?.apply(content.windows, expectedTitle: expectedTitle)
        }
    }

    private func apply(_ windows: [SCWindow], expectedTitle: String?) {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        candidates = Self.recordableWindows(windows, ownPID: ownPID, meetingBundleIDs: meetingBundleIDs)
        changeButton.isEnabled = !candidates.isEmpty
        let auto = VisualMemoryController.autoSelectMeetingWindow(
            from: windows, bundleIDs: meetingBundleIDs, expectedTitle: expectedTitle
        )
        if let auto {
            select(auto)
        } else {
            selectedWindowID = nil
            onSelectionChanged?(nil)
            windowLabel.stringValue = "No meeting window found. Use Change window to pick one."
        }
    }

    /// Normal app windows big enough to record: the meeting app's first, then others by app name.
    static func recordableWindows(_ windows: [SCWindow], ownPID: pid_t, meetingBundleIDs: [String]) -> [SCWindow] {
        let usable = windows.filter { window in
            guard let app = window.owningApplication, app.processID != ownPID else { return false }
            return window.windowLayer == 0 && window.frame.width > 200 && window.frame.height > 150
        }
        func rank(_ window: SCWindow) -> Int {
            let bundle = window.owningApplication?.bundleIdentifier ?? ""
            return meetingBundleIDs.firstIndex(of: bundle) ?? meetingBundleIDs.count
        }
        return usable.sorted { lhs, rhs in
            let (l, r) = (rank(lhs), rank(rhs))
            if l != r { return l < r }
            let (la, ra) = (lhs.owningApplication?.applicationName ?? "", rhs.owningApplication?.applicationName ?? "")
            if la != ra { return la.localizedCaseInsensitiveCompare(ra) == .orderedAscending }
            return lhs.frame.width * lhs.frame.height > rhs.frame.width * rhs.frame.height
        }
    }

    nonisolated static func menuTitle(appName: String, windowTitle: String?) -> String {
        let title = (windowTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let full = title.isEmpty ? appName : "\(appName) — \(title)"
        return full.count > 70 ? String(full.prefix(69)) + "…" : full
    }

    /// "Will record · Microsoft Teams" over the window title, without the app suffix Teams adds.
    nonisolated static func labels(appName: String?, windowTitle: String?) -> (heading: String, title: String) {
        let app = appName?.isEmpty == false ? appName! : "Window"
        let raw = (windowTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var title = raw
        for suffix in [" | Microsoft Teams", " - Microsoft Teams", " – Microsoft Teams"] where title.hasSuffix(suffix) {
            title = String(title.dropLast(suffix.count))
        }
        return ("Will record · \(app)", title.isEmpty ? "Untitled window" : title)
    }

    private func select(_ window: SCWindow) {
        selectedWindowID = window.windowID
        onSelectionChanged?(window.windowID)
        let (heading, title) = Self.labels(appName: window.owningApplication?.applicationName, windowTitle: window.title)
        headingLabel.stringValue = heading
        windowLabel.stringValue = title
        loadThumbnail(for: window)
    }

    private func loadThumbnail(for window: SCWindow) {
        thumbnailTask?.cancel()
        imageView.image = nil
        let configuration = SCStreamConfiguration()
        let scale = min(1, 400 / max(window.frame.width, 1))
        configuration.width = max(Int(window.frame.width * scale), 1)
        configuration.height = max(Int(window.frame.height * scale), 1)
        configuration.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let windowID = window.windowID
        thumbnailTask = Task { [weak self] in
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
                  !Task.isCancelled, let self, self.selectedWindowID == windowID else { return }
            self.imageView.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
    }

    @objc private func showWindowMenu(_ sender: NSButton) {
        let menu = NSMenu()
        var lastApp: String?
        for window in candidates {
            let app = window.owningApplication?.applicationName ?? "Window"
            if let lastApp, lastApp != app { menu.addItem(.separator()) }
            lastApp = app
            let item = NSMenuItem(
                title: Self.menuTitle(appName: app, windowTitle: window.title),
                action: #selector(pickWindow(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = NSNumber(value: window.windowID)
            item.state = window.windowID == selectedWindowID ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func pickWindow(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? NSNumber)?.uint32Value,
              let window = candidates.first(where: { $0.windowID == id }) else { return }
        select(window)
    }
}
