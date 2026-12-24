import Foundation

/// The last picture of each instance's screen, so that a stopped one still shows what it was doing.
public enum LastPicture {
    private static func file(_ instance: Instance) -> URL {
        GawportPaths.support.appendingPathComponent("pictures/\(instance.avdName).png")
    }

    public static func load(_ instance: Instance) -> Data? { try? Data(contentsOf: file(instance)) }

    /// Not of a deleted one: a look at it may have been under way, and its number is given out again.
    public static func keep(_ png: Data, of instance: Instance) {
        guard InstanceStore.shared.get(instance.id) != nil else { return }
        let file = file(instance)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? png.write(to: file, options: .atomic)
    }

    static func forget(_ instance: Instance) { try? FileManager.default.removeItem(at: file(instance)) }
}
