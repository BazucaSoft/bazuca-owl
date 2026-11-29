import AppKit

/// Owl in the menu bar: click to turn on/off (for the "Active For" duration), right-click or ⌃-click for the menu.
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let asleep = owlIcon(awake: false)
    private let awake = owlIcon(awake: true)

    private static let durations = [("Indefinitely", 0), ("5 Minutes", 5), ("10 Minutes", 10), ("15 Minutes", 15),
                                    ("30 Minutes", 30), ("1 Hour", 60), ("2 Hours", 120), ("5 Hours", 300)]

    override init() {
        super.init()
        guard let b = item.button else { return }
        b.target = self
        b.action = #selector(clicked)
        b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        b.setAccessibilityLabel("Bazuca Owl")
        update()
    }

    func update() {
        item.button?.image = active ? awake : asleep
        item.button?.setAccessibilityValue(active ? "Active, sleep prevented" : "Inactive, sleep allowed")
    }

    @objc private func clicked() {
        guard let e = NSApp.currentEvent else { return }
        if e.type == .rightMouseUp || e.modifierFlags.contains(.control) {
            // Attached only while open, so a left click keeps toggling instead of opening it.
            item.menu = makeMenu()
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            toggleActive()
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        if active {
            menu.addItem(withTitle: status(), action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
        }
        menu.addItem(durationMenu())
        menu.addItem(option("Activate when starting Bazuca Owl", \.activateAtStart))
        menu.addItem(option("Deactivate when going to sleep manually", \.deactivateOnSleep))
        menu.addItem(option("Deactivate when locking screen manually", \.deactivateOnLock))
        let keep = option("Keep apps active", \.keepAppsActive)
        let hint = "Prevents apps from becoming inactive and the screen saver from starting."
        if #available(macOS 14.4, *) { keep.subtitle = hint } else { keep.toolTip = hint }
        menu.addItem(keep)
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = startsAtLogin() ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Bazuca Owl", action: #selector(quit), keyEquivalent: "q").target = self
        return menu
    }

    private func status() -> String {
        guard let until else { return "Active, no time limit" }
        let m = max(1, Int((until.timeIntervalSinceNow / 60).rounded(.up)))
        return m >= 60 ? "Active, \(m / 60) h \(String(format: "%02d", m % 60)) min left" : "Active, \(m) min left"
    }

    /// How long a click keeps the Mac awake.
    private func durationMenu() -> NSMenuItem {
        let sub = NSMenu()
        for (name, minutes) in Self.durations {
            let mi = sub.addItem(withTitle: name, action: #selector(setDuration(_:)), keyEquivalent: "")
            mi.target = self
            mi.tag = minutes
            if minutes == config.duration { mi.state = .on }
        }
        let mi = NSMenuItem(title: "Active For", action: nil, keyEquivalent: "")
        mi.submenu = sub
        return mi
    }

    private func option(_ title: String, _ key: WritableKeyPath<Config, Bool>) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: #selector(toggle(_:)), keyEquivalent: "")
        mi.target = self
        mi.representedObject = key
        mi.state = config[keyPath: key] ? .on : .off
        return mi
    }

    /// Only saves the choice; if already active, starts over with the new duration.
    @objc private func setDuration(_ mi: NSMenuItem) {
        config.duration = mi.tag
        config.save()
        if active { activate(minutes: mi.tag) }
    }

    @objc private func toggle(_ mi: NSMenuItem) {
        guard let key = mi.representedObject as? WritableKeyPath<Config, Bool> else { return }
        config[keyPath: key].toggle()
        config.save()
        if key == \Config.keepAppsActive {
            checkPostAccess()
            apply()
        }
    }

    @objc private func toggleLogin(_ mi: NSMenuItem) { setStartAtLogin(mi.state == .off) }

    @objc private func quit() { exit(0) }  // launchd only restarts on a crash
}

/// Barn owl face as an 18 × 18 pt template image: round head, heart-shaped facial disc, beak line.
/// Asleep: closed eyes (the Mac may sleep). Awake: big round eyes (the Mac stays awake).
private func owlIcon(awake: Bool) -> NSImage {
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.set()
        let face = NSBezierPath()
        face.move(to: NSPoint(x: 9, y: 1.3))
        face.curve(to: NSPoint(x: 1.6, y: 9.6), controlPoint1: NSPoint(x: 4.6, y: 1.3), controlPoint2: NSPoint(x: 1.6, y: 4.8))
        face.curve(to: NSPoint(x: 9, y: 16.7), controlPoint1: NSPoint(x: 1.6, y: 13.9), controlPoint2: NSPoint(x: 4.8, y: 16.7))
        face.curve(to: NSPoint(x: 16.4, y: 9.6), controlPoint1: NSPoint(x: 13.2, y: 16.7), controlPoint2: NSPoint(x: 16.4, y: 13.9))
        face.curve(to: NSPoint(x: 9, y: 1.3), controlPoint1: NSPoint(x: 16.4, y: 4.8), controlPoint2: NSPoint(x: 13.4, y: 1.3))
        face.close()
        // Brows of the facial disc, from the top of the beak out to the sides of the head.
        face.move(to: NSPoint(x: 1.75, y: 10.6))
        face.curve(to: NSPoint(x: 9, y: 11.2), controlPoint1: NSPoint(x: 3.4, y: 14.4), controlPoint2: NSPoint(x: 8.0, y: 14.2))
        face.curve(to: NSPoint(x: 16.25, y: 10.6), controlPoint1: NSPoint(x: 10.0, y: 14.2), controlPoint2: NSPoint(x: 14.6, y: 14.4))
        face.move(to: NSPoint(x: 9, y: 11.2))
        face.line(to: NSPoint(x: 9, y: 3.4))
        face.lineWidth = 1.3
        face.lineCapStyle = .round
        face.lineJoinStyle = .round
        face.stroke()
        for x: CGFloat in [5.9, 12.1] {
            if awake {
                NSBezierPath(ovalIn: NSRect(x: x - 1.9, y: 8.6 - 1.9, width: 3.8, height: 3.8)).fill()
            } else {
                let lid = NSBezierPath()
                lid.appendArc(withCenter: NSPoint(x: x, y: 9.6), radius: 1.6, startAngle: 200, endAngle: 340)
                lid.lineWidth = 1.1
                lid.lineCapStyle = .round
                lid.stroke()
            }
        }
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Bazuca Owl"
    return img
}
