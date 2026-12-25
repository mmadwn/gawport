import CryptoKit
import Foundation

/// Our own home screen on a device, from `tools/gawport-home`, and the few apps that a new device starts with.
public enum GuestHome {
    static let package = "com.mmadwn.gawport.home"
    private static let home = "-a android.intent.action.MAIN -c android.intent.category.HOME"

    /// `GAWPORT_GUEST_HOME` names the one to use without a bundle.
    static var program: URL? { GawportPaths.bundled("gawport-home.apk", or: "GAWPORT_GUEST_HOME") }

    /// Apps of Android's image that most people never open, and that run, sync and update all the same. A new
    /// device has them switched off, not deleted. Until somebody switches one on, no app answers a mail
    /// address, a place on a map or a text message.
    ///
    /// Camera, Photos, Phone, Contacts and Clock stay on: other apps ask them for a picture, a call, a number
    /// or an alarm. So does Drive, because nothing else opens a PDF file. Google's home screen has to stay too,
    /// because it is what shows the recent apps.
    ///
    /// `AppList.java` has the same list.
    public static let unneeded = Set(usualNames.map(\.package))

    /// What they are called while the device has not said it.
    private static var usualNames: [(package: String, name: String)] {
        [("com.google.android.gm", "Gmail"), ("com.google.android.youtube", "YouTube"), ("com.google.android.apps.youtube.music", "YT Music"),
         ("com.google.android.apps.maps", "Maps"), ("com.google.android.googlequicksearchbox", "Google"), ("com.google.android.calendar", tr("Calendar")),
         ("com.google.android.apps.messaging", tr("Messages")), ("com.google.android.apps.safetyhub", tr("Safety")), ("com.android.stk", "SIM Toolkit")]
    }

    /// Told before somebody sets up a device that they already use, and after `gawport home`. It names the apps
    /// that are still on, as the grid does.
    public static func whatGoesOff(on instance: Instance) -> String {
        let seen = GuestApps.lastSeen(instance), keptOn = InstanceStore.shared.get(instance.id)?.keptOn ?? []
        // A list that the helper did not make has none of Android's own apps.
        let names = seen.contains(where: \.isSystem)
            ? seen.filter { unneeded.contains($0.package) && $0.isOff != true && !keptOn.contains($0.package) }.map(\.name)
            : usualNames.filter { !keptOn.contains($0.package) }.map(\.name)
        guard !names.isEmpty else { return tr("All apps stay as they are.") }
        let list = names.formatted(.list(type: .and).locale(Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")))
        return tr("To save memory, Gawport switches off \(list). Nothing is deleted: a click on an app under “Came with Android” switches it on again. Apps that you switched on in Gawport stay on.")
    }

    /// Android may refuse for a passing reason, but not at every start.
    private static let mostRefusals = 3

    /// Sets up a new device. Done once: from then on the home screen and the apps are up to the person who
    /// uses it, as they are on devices from before there was ours.
    static func giveOnce(to id: String) {
        guard let instance = InstanceStore.shared.get(id), instance.hasHome == false, let adb = Engine.adb(instance) else { return }
        do {
            // A try before this one may have ended halfway, and somebody has switched an app on since.
            if try unneeded.isDisjoint(with: adb.packages("-d")) { try switchOffUnneeded(on: adb, of: id) }
        } catch { note("the apps that nobody needs are still on", error, instance) }
        do {
            try put(on: adb, of: id)
        } catch {
            note("the home screen was not set", error, instance)
            // Stopped in the middle, it has refused nothing.
            guard LifecycleStore.shared.snapshot(instance.avdName).phase == .ready else { return }
            let refusals = (instance.homeRefusals ?? 0) + 1, isLast = refusals >= mostRefusals
            // From then on it is like a device from before there was ours.
            InstanceStore.shared.update(id) { ($0.hasHome, $0.homeRefusals) = isLast ? (nil, nil) : (false, refusals) }
            if isLast { GuestHelper.note("the home screen is not tried again: it failed at \(refusals) starts", in: instance.logFile) }
        }
    }

    /// Sets up any device because somebody asked for it, with our wallpaper unless they chose one.
    public static func use(on instance: Instance) throws {
        guard Engine.refresh(instance).isRunning else { throw GawportError.failed(tr("\(instance.name) is not running.")) }
        let adb = try Actions.adb(for: instance)
        // Ours may be replaced here too.
        InstanceStore.shared.update(instance.id) { if $0.hasHome == true { $0.hasHome = false } }
        do { try put(on: adb, of: instance.id) } catch {
            note("the home screen was not set", error, instance)
            throw GawportError.failed(tr("Android did not take the home screen. The one it had is still there."))
        }
        Wallpaper.offer(to: instance, adb)
        do { try switchOffUnneeded(on: adb, of: instance.id) } catch {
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
            guard now.isHome else { return try install(on: adb) }
            // Until it is back, a missing one was not uninstalled by anybody. The next start puts it there.
            InstanceStore.shared.update(id) { $0.hasHome = false }
            try install(on: adb)
            try choose(on: adb, of: id)
            _ = try adb.shell(comeBack, timeout: Adb.probeTimeout)
        } catch { note("the home screen was not brought up to date", error, instance) }
    }

    /// Switches one of Android's own apps on, or one that no other app needs off.
    public static func setOn(_ isOn: Bool, _ package: String, on instance: Instance) throws {
        guard isOn || unneeded.contains(package) else { throw GawportError.failed(tr("Other apps rely on \(package), so it stays on.")) }
        _ = try Actions.adb(for: instance).shell("pm \(isOn ? "enable" : "disable-user") --user 0 \(package)", timeout: Adb.probeTimeout)
        guard unneeded.contains(package) else { return }
        InstanceStore.shared.update(instance.id) { $0.keptOn = isOn ? ($0.keptOn ?? []).union([package]) : $0.keptOn?.subtracting([package]) }
    }

    // MARK: - Steps

    private static func switchOffUnneeded(on adb: Adb, of id: String) throws {
        let unneeded = unneeded.subtracting(InstanceStore.shared.get(id)?.keptOn ?? [])
        guard !unneeded.isEmpty else { return }
        // Not every image has all of them, so what `pm` says about one does not count, only what is left.
        _ = try adb.shell("for p in \(unneeded.sorted().joined(separator: " ")); do pm disable-user --user 0 $p; done >/dev/null 2>&1; true", timeout: 60)
        let left = try unneeded.intersection(adb.packages("-e"))
        guard left.isEmpty else { throw GawportError.failed(left.sorted().joined(separator: ", ")) }
    }

    /// Installs it, makes it the home screen and waits until it shows.
    private static func put(on adb: Adb, of id: String) throws {
        if try look(adb).copy != ours() { try install(on: adb) }
        try choose(on: adb, of: id)
        // It is chosen, so a busy Android shows it later.
        _ = try? adb.shell("am start -W \(home)", timeout: 30)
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

    /// From here on, which one it is is up to the person who uses the device.
    private static func choose(on adb: Adb, of id: String) throws {
        // Android 9 has no roles yet.
        _ = try adb.shell("cmd role add-role-holder android.app.role.HOME \(package) || cmd package set-home-activity \(package)/.Home", timeout: Adb.probeTimeout)
        guard try look(adb).isHome else { throw GawportError.failed("Android kept its own home screen") }
        InstanceStore.shared.update(id) { ($0.hasHome, $0.homeRefusals) = (true, nil) }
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
