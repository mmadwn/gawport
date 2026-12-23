import AppKit
@testable import GawportApp
@testable import GawportCore

@MainActor
private func main(_ name: String, _ size: CGSize = CGSize(width: 1020, height: 680), then: @escaping (NSWindow) -> Void = { _ in },
                  _ model: @escaping () -> AppModel) -> GalleryScene {
    .window("main-" + name, size, then: then) { MainView().environmentObject(model()) }
}

/// The device that is looked at comes first in the list.
@MainActor
private func three(_ first: Instance, _ state: AppModel.Live, operations: [String: AppModel.Operation] = [:]) -> AppModel {
    AppModel(showing: [first] + [Samples.pixel, Samples.racing, Samples.tablet].filter { $0.id != first.id },
             live: [first.id: state], operations: operations)
}

/// Twelve devices in every state there is, and the one with the longest name in front.
@MainActor
private func crowd(_ state: AppModel.Live) -> AppModel {
    AppModel(showing: Samples.twelve, live: ["1": state, "3": Samples.running(Samples.tablet, Samples.homeTablet), "4": Samples.starting, "5": Samples.failed],
             deleted: Engine.TrashRecord(instance: Samples.device(13, Samples.longName), avdTrash: URL(fileURLWithPath: "/"), iniTrash: nil))
}

@MainActor let mainWindowScenes = [
    main("empty") { AppModel(showing: []) },
    main("running-apps") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720)) },
    main("running-apps-landscape") { three(Samples.racing, Samples.running(Samples.racing, Samples.game)) },
    main("running-apps-none") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, [])) },
    main("running-apps-worst") { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("running-apps-worst-small", CGSize(width: 760, height: 480)) { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("running-phone", then: { $0.pick(segment: 1) }) { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720)) },
    main("running-phone-worst", CGSize(width: 1020, height: 1180), then: { $0.pick(segment: 1) }) {
        var device = Samples.device(1, Samples.longName, image: "system-images;android-36.1;google_apis;arm64-v8a")
        (device.sharesFolder, device.forwardsNotifications, device.usesMacCamera) = (true, true, true)
        return three(device, Samples.running(device, Samples.home720))
    },
    main("starting") { three(Samples.pixel, Samples.starting) },
    main("busy") {
        three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720), operations: ["1": .init(title: tr("installing \("a-rather-long-file-name-of-a-game-1.2.3.xapk")"))])
    },
    main("restoring") {
        AppModel(showing: [Samples.pixel], live: ["1": Samples.running(Samples.pixel, Samples.home720)],
                 results: ["1": tr("freed \(1240) MB of memory and \(3318) MB of storage")], isRestoring: true)
    },
    main("stopped") { three(Samples.pixel, Samples.stopped) },
    main("stopped-landscape") { three(Samples.racing, Samples.stopped) },
    main("failed") { three(Samples.pixel, Samples.failed) },
    main("failed-worst") { crowd(Samples.failed) },
]
