import CryptoKit
import Foundation

/// Our own home screen on a device, from `tools/gawport-home`, and the few apps that a new device starts with.
public enum GuestHome {
    static let package = "com.mmadwn.gawport.home"
    private static let home = "-a android.intent.action.MAIN -c android.intent.category.HOME"

    /// `GAWPORT_GUEST_HOME` names the one to use without a bundle.
    static var program: URL? { GuestHelper.bundled("gawport-home.apk", or: "GAWPORT_GUEST_HOME") }

    /// Apps of Android's image that most people never open, and that run, sync and update all the same. A new
    /// device has them switched off, not deleted. Until somebody switches one on, no app answers a mail
    /// address, a place on a map or a text message.
    ///
    /// Camera, Photos, Phone, Contacts and Clock stay on: other apps ask them for a picture, a call, a number
    /// or an alarm. So does Drive, because nothing else opens a PDF file. Google's home screen has to stay too,
    /// because it is what shows the recent apps.
    public static let unneeded: Set<String> = [
        "com.google.android.gm", "com.google.android.youtube", "com.google.android.apps.youtube.music", "com.google.android.apps.maps",
        "com.google.android.googlequicksearchbox", "com.google.android.calendar",
        "com.google.android.apps.messaging", "com.google.android.apps.safetyhub", "com.android.stk",
    ]

    /// Sets up a new device. Done once: from then on the home screen and the apps are up to the person who
    /// uses it, as they are on devices from before there was ours.
    static func giveOnce(to id: String) {
        guard let instance = InstanceStore.shared.get(id), instance.hasHome == false, let adb = Engine.adb(instance) else { return }
        do {
            // A try before this one may have ended halfway, and somebody has switched an app on since.
            if try unneeded.isDisjoint(with: adb.packages("-d")) { try switchOffUnneeded(on: adb) }
        } catch { note("the apps that nobody needs are still on", error, instance) }
        do {
            try put(on: adb)
            InstanceStore.shared.update(id) { $0.hasHome = true }
        } catch {
            // It is tried again after the next boot.
            note("the home screen was not set", error, instance)
        }
    }

    /// Sets up any device because somebody asked for it, with our wallpaper unless they chose one.
    public static func use(on instance: Instance) throws {
        guard Engine.refresh(instance).isRunning else { throw GawportError.failed(tr("\(instance.name) is not running.")) }
        let adb = try Actions.adb(for: instance)
        do { try put(on: adb) } catch {
            note("the home screen was not set", error, instance)
            throw GawportError.failed(tr("Android did not take the home screen. The one it had is still there."))
        }
        InstanceStore.shared.update(instance.id) { $0.hasHome = true }
        Wallpaper.offer(to: instance, adb)
        do { try switchOffUnneeded(on: adb) } catch {
            note("the apps that nobody needs are still on", error, instance)
            throw GawportError.failed(tr("The home screen is set, but some of Android's own apps are still on. The log says which."))
        }
    }

    /// Replaces ours with the one that this Gawport brings. Whoever chose another home screen keeps it, and
    /// whoever uninstalled ours does not get it back.
    static func keepCurrent(on id: String) {
        guard let instance = InstanceStore.shared.get(id), instance.hasHome == true, let adb = Engine.adb(instance) else { return }
        do {
            let now = try look(adb)
            guard let copy = now.copy, try copy != ours() else { return }
            try install(on: adb)
            if now.isHome {
                try choose(on: adb)
                _ = try adb.shell(comeBack, timeout: Adb.probeTimeout)
            }
        } catch { note("the home screen was not brought up to date", error, instance) }
    }

    /// Switches one of Android's own apps on, or one that no other app needs off.
    public static func setOn(_ isOn: Bool, _ package: String, on instance: Instance) throws {
        guard isOn || unneeded.contains(package) else { throw GawportError.failed(tr("Other apps rely on \(package), so it stays on.")) }
        _ = try Actions.adb(for: instance).shell("pm \(isOn ? "enable" : "disable-user") --user 0 \(package)", timeout: Adb.probeTimeout)
    }

    // MARK: - Steps

    private static func switchOffUnneeded(on adb: Adb) throws {
        // Not every image has all of them, so what `pm` says about one does not count, only what is left.
        _ = try adb.shell("for p in \(unneeded.sorted().joined(separator: " ")); do pm disable-user --user 0 $p; done >/dev/null 2>&1; true", timeout: 60)
        let left = try unneeded.intersection(adb.packages("-e"))
        guard left.isEmpty else { throw GawportError.failed(left.sorted().joined(separator: ", ")) }
    }

    /// Installs it, makes it the home screen and waits until it shows.
    private static func put(on adb: Adb) throws {
        if try look(adb).copy != ours() { try install(on: adb) }
        try choose(on: adb)
        _ = try adb.shell("am start -W \(home)", timeout: 30)
    }

    /// The copy on the device, by its SHA-256, and whether it is the home screen.
    private static func look(_ adb: Adb) throws -> (copy: String?, isHome: Bool) {
        let lines = try adb.shell("""
        f=$(pm path \(package) | head -n 1 | cut -d: -f2); [ -n "$f" ] && sha256sum "$f"; \
        cmd package resolve-activity --brief \(home) | tail -n 1
        """, timeout: Adb.probeTimeout).split(whereSeparator: \.isNewline)
        let copy = lines.first { $0.contains("/base.apk") }?.split(separator: " ").first.map(String.init)
        return (copy, lines.last?.hasPrefix("\(package)/") == true)
    }

    private static func bundled() throws -> URL {
        guard let program else { throw GawportError.failed("gawport-home.apk is missing") }
        return program
    }

    /// The SHA-256 of the one that this Gawport brings.
    private static func ours() throws -> String {
        SHA256.hash(data: try Data(contentsOf: bundled())).map { String(format: "%02x", $0) }.joined()
    }

    private static func install(on adb: Adb) throws {
        let program = try bundled()
        // Every build has a signature of its own, and Android takes none for another. It keeps nothing.
        _ = try adb.uninstall(package: package)
        let result = try adb.run(["install", program.path], timeout: 60)
        guard result.ok, result.out.contains("Success") else { throw GawportError.failed(result.combined) }
    }

    private static func choose(on adb: Adb) throws {
        // Android 9 has no roles yet.
        _ = try adb.shell("cmd role add-role-holder android.app.role.HOME \(package) || cmd package set-home-activity \(package)/.Home", timeout: Adb.probeTimeout)
        guard try look(adb).isHome else { throw GawportError.failed("Android kept its own home screen") }
    }

    /// Android sometimes starts with its own home screen before it has read which one was chosen. This puts
    /// ours in its place if it is the chosen one, and leaves an app that is open alone.
    static let comeBack = """
    dumpsys activity activities 2>/dev/null | grep -m 1 topResumedActivity | grep -qE 'NexusLauncherActivity|QuickstepLauncher' \
    && cmd package resolve-activity --brief \(home) | grep -q '^\(package)/' && am start \(home) >/dev/null; true
    """

    private static func note(_ what: String, _ error: Error, _ instance: Instance) {
        GuestHelper.note("\(what): \(error.localizedDescription)", in: instance.logFile)
    }
}
