import Foundation

let home = String(cString: getenv("HOME"))
let configDir = home + "/.config/owl"
let configPath = configDir + "/config"
let lockPath = configDir + "/lock"
/// Written only for a restart after a permission change, so an active owl stays active.
let resumePath = configDir + "/resume"

struct Config {
    var duration = 0  // minutes; 0 = indefinitely
    var activateAtStart = false
    var deactivateOnSleep = true
    var deactivateOnLock = true
    var keepAppsActive = false

    static func load() -> Config {
        var c = Config()
        guard let text = try? String(contentsOfFile: configPath, encoding: .utf8) else { return c }
        for line in text.split(separator: "\n") {
            let kv = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, !kv[0].hasPrefix("#") else { continue }
            let on = kv[1] == "on"
            switch kv[0] {
            case "duration": c.duration = max(0, Int(kv[1]) ?? 0)
            case "activate-at-start": c.activateAtStart = on
            case "deactivate-on-sleep": c.deactivateOnSleep = on
            case "deactivate-on-lock": c.deactivateOnLock = on
            case "keep-apps-active": c.keepAppsActive = on
            default: break
            }
        }
        return c
    }

    func save() {
        try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
        func f(_ b: Bool) -> String { b ? "on" : "off" }
        let out = """
            # owl — written by the menu bar icon (can also be edited by hand)
            duration = \(duration)
            activate-at-start = \(f(activateAtStart))
            deactivate-on-sleep = \(f(deactivateOnSleep))
            deactivate-on-lock = \(f(deactivateOnLock))
            keep-apps-active = \(f(keepAppsActive))

            """
        try? out.write(toFile: configPath, atomically: true, encoding: .utf8)
    }
}

var config = Config()
