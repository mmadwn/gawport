import AppKit
@testable import GawportApp

// Pictures of every screen of the app, without showing a window, so it also works while the Mac is
// locked: swift run GawportGallery <folder> [part of a scene's name …]
//
// Each look and language is a process of its own: macOS settles both at launch. They run from a
// throwaway bundle, which is where texts are looked up, in a throwaway home. GALLERY_STRONG=1 shows
// the brand's colours as they are with Increase Contrast.

let scenes = brandScenes + firstRunScenes + mainWindowScenes + formScenes + toolScenes + updateScenes + playerScenes
let looks = ["light", "dark"], languages = ["en", "id"]
let environment = ProcessInfo.processInfo.environment

func picture(_ scene: String, _ look: String, _ language: String, in folder: URL) -> URL {
    folder.appendingPathComponent("\(look)-\(language)-\(scene).png")
}

if let look = environment["GALLERY_LOOK"], let language = environment["GALLERY_LANGUAGE"], let folder = environment["GALLERY_FOLDER"],
   let names = environment["GALLERY_SCENES"]?.split(separator: " ").map(String.init) {
    Camera.prepare(isDark: look == "dark")
    NSColor.isAlwaysStrong = environment["GALLERY_STRONG"] != nil
    URLProtocol.registerClass(OfflineGoogle.self)
    for scene in scenes where names.contains(scene.name) {
        Samples.resetHome()
        try Camera.shoot(scene).write(to: picture(scene.name, look, language, in: URL(fileURLWithPath: folder)))
    }
    exit(0)
}

let wanted = CommandLine.arguments.dropFirst(2)
let names = scenes.map(\.name).filter { name in wanted.isEmpty || wanted.contains { name.contains($0) } }
guard CommandLine.arguments.count > 1, !names.isEmpty else {
    print("usage: GawportGallery <folder> [part of a scene's name …]\n\nscenes: " + scenes.map(\.name).joined(separator: ", "))
    exit(64)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1]), files = FileManager.default
try files.createDirectory(at: folder, withIntermediateDirectories: true)

let scratch = files.temporaryDirectory.appendingPathComponent("gawport-gallery-\(ProcessInfo.processInfo.processIdentifier)")
let contents = scratch.appendingPathComponent("Gallery.app/Contents"), program = contents.appendingPathComponent("MacOS/Gallery")
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
try files.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
try files.copyItem(at: root.appendingPathComponent("Resources"), to: contents.appendingPathComponent("Resources"))
try files.copyItem(at: Bundle.main.executableURL!, to: program)
let version = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
let info: [String: Any] = ["CFBundleExecutable": "Gallery", "CFBundleIdentifier": "com.mmadwn.gawport.gallery",
                           "CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": languages, "CFBundleShortVersionString": version]
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))

var children: [Process] = []
for look in looks {
    for language in languages {
        let home = scratch.appendingPathComponent("\(look)-\(language)")
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        let child = Process()
        child.executableURL = program
        child.arguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "id" ? "id_ID" : "en_US"]
        child.environment = environment.filter { !$0.key.hasPrefix("ANDROID_") && !$0.key.hasPrefix("GAWPORT_") }.merging([
            "HOME": home.path, "CFFIXED_USER_HOME": home.path, "GALLERY_LOOK": look, "GALLERY_LANGUAGE": language,
            "GALLERY_FOLDER": folder.path, "GALLERY_SCENES": names.joined(separator: " "),
        ]) { $1 }
        try child.run()
        children.append(child)
    }
}
children.forEach { $0.waitUntilExit() }
try? files.removeItem(at: scratch)
guard children.allSatisfy({ $0.terminationStatus == 0 }) else {
    print("a scene could not be rendered")
    exit(1)
}
for look in looks {
    let sheet = ContactSheet.make(names.flatMap { name in languages.map { picture(name, look, $0, in: folder) } }, isDark: look == "dark")
    try sheet.write(to: folder.appendingPathComponent("contact-\(look).png"))
}
print("\(names.count) scenes, \(names.count * looks.count * languages.count) pictures in \(folder.path)")
