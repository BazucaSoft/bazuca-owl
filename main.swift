import AppKit
import IOKit.pwr_mgt
import Security
import ServiceManagement

var menuBar: MenuBar!

let label = "com.bazucasoft.owl"  // bundle id, also the launchd label
let plistPath = home + "/Library/LaunchAgents/\(label).plist"  // macOS 12 and ad-hoc builds (see signedWithTeam)
let logPath = home + "/Library/Logs/owl.log"
let timeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss "; return f }()

func note(_ s: String) { fputs(timeFormat.string(from: Date()) + s + "\n", stderr) }

// MARK: - Keeping the Mac awake

/// What a click on the owl does: on for the "Active For" duration, or off.
func toggleActive() {
    if active { deactivate() } else { activate(minutes: config.duration) }
}

/// Opening Bazuca Owl while it runs (Finder, Spotlight, Launchpad) does the same as a click on the owl.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        toggleActive()
        return false
    }
}

private let appDelegate = AppDelegate()

private(set) var active = false
private(set) var until: Date?  // nil while active = no time limit
private var endTimer: DispatchSourceTimer?
private var assertion: IOPMAssertionID = 0
private var sessionActive = true

func activate(minutes: Int) {
    endTimer?.cancel()
    endTimer = nil
    active = true
    until = nil
    if minutes > 0 {
        until = Date() + TimeInterval(minutes * 60)
        // Wall-clock deadline: it keeps counting during sleep and fires on wake if the time ran out.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(wallDeadline: .now() + .seconds(minutes * 60), leeway: .seconds(1))
        t.setEventHandler { deactivate() }
        t.resume()
        endTimer = t
    }
    apply()
}

func deactivate() {
    endTimer?.cancel()
    endTimer = nil
    active = false
    until = nil
    apply()
}

/// One display-sleep assertion, held only while active and while this user's session is on screen
/// (fast user switching hands the screen to someone else). It also keeps the Mac from idle sleep.
func apply() {
    let on = active && sessionActive
    if on, assertion == 0 {
        let r = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Bazuca Owl keeps the Mac awake" as CFString, &assertion)
        if r != kIOReturnSuccess { note("Could not create the power assertion (\(r)).") }
    } else if !on, assertion != 0 {
        IOPMAssertionRelease(assertion)
        assertion = 0
    }
    if on && config.keepAppsActive { startActivity() } else { stopActivity() }
    menuBar.update()
}

// MARK: - Keep apps active

/// Once input has been idle for `idleLimit`, a mouse move to where the cursor already is resets the idle time
/// that apps (e.g. a chat app going "Away") and the screen saver watch. A single one-shot timer is set for
/// the moment the idle time would reach the limit, so it wakes at most once per limit and never polls.
private let idleLimit = 50.0  // seconds; below the shortest screen saver delay (1 minute)
private var activityTimer: DispatchSourceTimer?

private func startActivity() {
    guard activityTimer == nil else { return }
    let t = DispatchSource.makeTimerSource(queue: .main)
    t.setEventHandler { checkIdle() }
    activityTimer = t
    checkIdle()
    t.resume()
}

private func stopActivity() {
    activityTimer?.cancel()
    activityTimer = nil
}

private func checkIdle() {
    guard let t = activityTimer else { return }
    let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    var next = idleLimit - idle
    if next <= 1 {
        if let e = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                           mouseCursorPosition: CGEvent(source: nil)?.location ?? .zero, mouseButton: .left) {
            e.post(tap: .cghidEventTap)
        }
        next = idleLimit
    }
    t.schedule(deadline: .now() + next, leeway: .seconds(2))
}

/// Posting events needs Accessibility. Asked for when "Keep apps active" is turned on.
func checkPostAccess() {
    guard config.keepAppsActive, !CGPreflightPostEventAccess() else { return }
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)  // also lists the app in System Settings
    note("Missing Accessibility permission (needed for \"Keep apps active\"): System Settings → Privacy & Security → Accessibility.")
}

// MARK: - Daemon

func runDaemon() {
    // launchd can't put "~" in the bundled plist's StandardErrorPath, so the log is opened here.
    if isatty(STDERR_FILENO) == 0 { freopen(logPath, "a", stderr); setvbuf(stderr, nil, _IOLBF, 0) }  // freopen makes it fully buffered
    try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
    let lock = open(lockPath, O_CREAT | O_RDWR, 0o644)
    // A copy that is handing over (see setStartAtLogin) may still hold the lock for a moment.
    var locked = false
    for _ in 0..<50 where lock >= 0 {
        if flock(lock, LOCK_EX | LOCK_NB) == 0 { locked = true; break }
        usleep(100_000)
    }
    guard locked else { note("owl is already running."); exit(1) }
    startAtLoginOnFirstOpen()

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = appDelegate
    config = Config.load()
    menuBar = MenuBar()

    if let s = try? String(contentsOfFile: resumePath, encoding: .utf8), let end = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
        let left = end - Date().timeIntervalSince1970
        if end == 0 { activate(minutes: 0) } else if left > 0 { activate(minutes: max(1, Int((left / 60).rounded()))) }
    } else if config.activateAtStart {
        activate(minutes: config.duration)
    }
    try? FileManager.default.removeItem(atPath: resumePath)
    checkPostAccess()

    let ws = NSWorkspace.shared.notificationCenter
    ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
        // Idle sleep can't happen while active, so a sleep now was asked for (menu, lid, power button).
        if active && config.deactivateOnSleep { deactivate() }
    }
    ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
        sessionActive = false
        apply()
    }
    ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
        sessionActive = true
        apply()
    }
    let dist = DistributedNotificationCenter.default()
    dist.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
        // The display can't idle off while active, so a lock now was done by hand.
        if active && config.deactivateOnLock { deactivate() }
    }
    // Permission answers are cached for the life of the process: when Accessibility is granted, exit and let
    // launchd start a new one (KeepAlive restarts on a non-zero exit), keeping the current state.
    dist.addObserver(forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
        guard config.keepAppsActive, !CGPreflightPostEventAccess() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            prepareToQuit()
            note("Accessibility settings changed: restarting.")
            exit(1)
        }
    }
    app.run()
}

// MARK: - Commands

@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

func install() {
    guard enableStartAtLogin(), let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { exit(1) }
    print("""
        Installed: owl starts now and at every login.
        "Keep apps active" needs Accessibility permission for \(exe).
        Log: ~/Library/Logs/owl.log
        """)
}

// MARK: - Start at login

/// Started by launchd as the login item (not opened from Finder, Spotlight or Terminal).
let isLoginItem = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label

/// Starts the app at every login, and now. Errors go to the log.
@discardableResult
func enableStartAtLogin() -> Bool {
    guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return false }
    if #available(macOS 13, *), signedWithTeam() {
        // Registered from inside the app, Login Items shows it with the app's name and icon.
        // Unregister first so a rebuilt app is the one that runs.
        legacyUninstall()
        let service = SMAppService.agent(plistName: "\(label).plist")
        try? service.unregister()
        do { try service.register() } catch { note("Could not register \(label): \(error)"); return false }
        if service.status == .requiresApproval {
            note("Turn on Bazuca Owl in System Settings > General > Login Items.")
            SMAppService.openSystemSettingsLoginItems()
        }
        return true
    }
    unregisterAgent()
    return legacyInstall(exe)
}

func startsAtLogin() -> Bool {
    if #available(macOS 13, *), signedWithTeam() { return SMAppService.agent(plistName: "\(label).plist").status == .enabled }
    return FileManager.default.fileExists(atPath: plistPath)
}

/// The first time the app is opened (Finder, Spotlight) it also starts at every login, and the login item takes over.
func startAtLoginOnFirstOpen() {
    let flag = configDir + "/opened"
    guard !isLoginItem, isatty(STDIN_FILENO) == 0, !FileManager.default.fileExists(atPath: flag) else { return }
    FileManager.default.createFile(atPath: flag, contents: nil)
    if enableStartAtLogin(), startsAtLogin() { prepareToQuit(); exit(0) }
}

/// Removing the login item also stops the process it started, so the running copy hands over: to the login item
/// when turning it on, to a new copy of the app when turning it off.
func setStartAtLogin(_ on: Bool) {
    if on {
        if enableStartAtLogin(), startsAtLogin() { prepareToQuit(); exit(0) }
        return
    }
    let open = NSWorkspace.OpenConfiguration()
    open.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: open) { _, _ in
        DispatchQueue.main.async { prepareToQuit(); uninstall(); exit(0) }
    }
}

/// Before another copy takes over (see setStartAtLogin and the Accessibility restart): it carries on where this one stopped.
func prepareToQuit() {
    if active { try? String(until?.timeIntervalSince1970 ?? 0).write(toFile: resumePath, atomically: true, encoding: .utf8) }
}

func legacyInstall(_ exe: String) -> Bool {
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array><string>\(exe)</string><string>run</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
            <key>ProcessType</key><string>Interactive</string>
            <key>StandardErrorPath</key><string>\(logPath)</string>
        </dict>
        </plist>

        """
    do { try plist.write(toFile: plistPath, atomically: true, encoding: .utf8) } catch {
        note("Could not write \(plistPath): \(error)"); return false
    }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    sleep(2)  // bootstrap right after bootout fails with error 5
    guard run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plistPath]) == 0 else {
        note("launchctl failed to load \(plistPath)."); return false
    }
    return true
}

func legacyUninstall() {
    guard FileManager.default.fileExists(atPath: plistPath) else { return }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    try? FileManager.default.removeItem(atPath: plistPath)
}

/// SMAppService pins the login item to the app's signature: an ad-hoc signed build (no team) is refused after every
/// rebuild or update (OS_REASON_CODESIGNING), so those builds use a LaunchAgent in ~/Library/LaunchAgents instead.
func signedWithTeam() -> Bool {
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
    else { return false }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil
}

func unregisterAgent() {
    if #available(macOS 13, *) { try? SMAppService.agent(plistName: "\(label).plist").unregister() }
}

func uninstall() {
    unregisterAgent()
    legacyUninstall()
    print("Removed start at login.")
}

func help() {
    print("""
        owl — keeps the Mac awake (menu bar owl: click to toggle, right-click for options;
        opening Bazuca Owl toggles too)

        Commands:
          owl install      start automatically at login (launchd)
          owl uninstall    remove start at login
          owl run          run in the foreground
          owl help         show this list

        Config: ~/.config/owl/config
        """)
}

// MARK: - main

setvbuf(stdout, nil, _IOLBF, 0)
var args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn") }
// Opened from Finder, Spotlight or Launchpad while not running (no arguments, no terminal): run.
if args.isEmpty && isatty(STDIN_FILENO) == 0 { args = ["run"] }

switch args.first {
case "run": runDaemon()
case "install": install()
case "uninstall": uninstall()
case nil, "help", "-h", "--help": help()
default:
    note("Unknown command: \(args[0])\n")
    help()
    exit(1)
}
