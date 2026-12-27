import AppKit
@testable import GawportApp
@testable import GawportCore

@MainActor
private func main(_ name: String, _ size: CGSize = CGSize(width: 1020, height: 680), then: @escaping (NSWindow) -> Void = { _ in },
                  _ model: @escaping () -> AppModel) -> GalleryScene {
    .window("main-" + name, size, then: then) { MainView().environmentObject(model()) }
}

/// The device that is looked at comes first in the list. The others are as they were left.
@MainActor
private func three(_ first: Instance, _ state: AppModel.Live, operations: [String: AppModel.Operation] = [:], results: [String: String] = [:]) -> AppModel {
    var live = ["1": Samples.stopped(), "2": Samples.stopped(Samples.game), "3": Samples.new]
    live[first.id] = state
    return AppModel(showing: [first] + [Samples.pixel, Samples.racing, Samples.tablet].filter { $0.id != first.id },
                    live: live, operations: operations, results: results)
}

/// Twelve devices in every state there is, and the one with the longest name in front.
@MainActor
private func crowd(_ state: AppModel.Live) -> AppModel {
    AppModel(showing: Samples.twelve, live: [
        "1": state, "2": Samples.stopped(Samples.homeLandscape), "3": Samples.running(Samples.tablet, Samples.homeTablet), "4": Samples.starting(),
        "5": Samples.failed(), "6": Samples.stopped(Samples.game), "7": Samples.stopped(nil), "8": Samples.stopped(), "9": Samples.new,
    ], deleted: Engine.TrashRecord(instance: Samples.device(13, Samples.longName), avdTrash: URL(fileURLWithPath: "/"), iniTrash: nil))
}

/// Never started, so without apps too.
@MainActor
private func fresh(_ device: Instance, _ state: AppModel.Live) -> AppModel {
    Samples.keep([], of: device)
    return three(device, state)
}

private let small = CGSize(width: 760, height: 480)

@MainActor let mainWindowScenes = [
    main("empty") { AppModel(showing: []) },
    main("empty-small", small) { AppModel(showing: []) },
    main("running-apps") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720)) },
    main("running-apps-landscape") { three(Samples.racing, Samples.running(Samples.racing, Samples.game)) },
    main("running-apps-tablet") { three(Samples.tablet, Samples.running(Samples.tablet, Samples.homeTablet)) },
    main("running-apps-turned") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.game)) },
    main("running-apps-open") {
        var device = Samples.pixel
        device.showsAllApps = true
        return three(device, Samples.running(device, Samples.home720))
    },
    main("running-apps-system") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, Samples.apps.filter(\.isSystem))) },
    main("running-apps-none") { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, [])) },
    main("running-apps-worst") { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("running-apps-worst-small", small) { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("sidebar-end", then: { $0.scrollListToEnd() }) { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("running-apps-landscape-small", small) { three(Samples.racing, Samples.running(Samples.racing, Samples.game)) },
    main("running-apps-large", CGSize(width: 1600, height: 1000)) { crowd(Samples.running(Samples.twelve[0], Samples.home720, Samples.fortyApps)) },
    main("filter", then: { $0.type("no", into: NSSearchField.self) }) { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, Samples.fortyApps)) },
    main("filter-nothing", then: { $0.type("Tetris", into: NSSearchField.self) }) { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, Samples.fortyApps)) },
    main("running-phone", then: { $0.pick(segment: 1) }) { three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720)) },
    main("running-phone-worst", CGSize(width: 1020, height: 1180), then: { $0.pick(segment: 1) }) {
        var device = Samples.device(1, Samples.longName, image: "system-images;android-36.1;google_apis;arm64-v8a")
        (device.sharesFolder, device.forwardsNotifications, device.usesMacCamera) = (true, true, true)
        return three(device, Samples.running(device, Samples.home720))
    },
    .window("main-device-testing", CGSize(width: 460, height: 860)) {
        DeviceTab(instance: Samples.device(1, "Pixel", image: "system-images;android-36.1;google_apis;arm64-v8a"), isReady: true, showsTesting: true)
            .padding(.horizontal, 20).background(.stage).capsuleButtons().environmentObject(AppModel(showing: []))
    },
    .window("main-drop") {
        let state = Samples.running(Samples.pixel, Samples.home720)
        InstanceDetail(instance: Samples.pixel, state: state, dropped: [URL(fileURLWithPath: "/game.apk")])
            .environmentObject(three(Samples.pixel, state)).background(.stage).toolbarBackground(.hidden, for: .windowToolbar)
    },
    .window("main-drop-photo") { DropHint(files: [URL(fileURLWithPath: "/photo.jpg")]).frame(maxWidth: .infinity, maxHeight: .infinity).background(.stage) },
    .window("main-drop-both", CGSize(width: 320, height: 640)) { DropHint().frame(maxWidth: .infinity, maxHeight: .infinity).background(.stage) },
    GalleryScene(name: "main-question", make: {
        let named = [("com.google.android.gm", "Gmail"), ("com.google.android.apps.maps", "Maps"), ("com.google.android.apps.safetyhub", "Safety")]
        let apps = Samples.apps + named.map { GuestApp(package: $0.0, name: $0.1, version: "", isSystem: true) }
        let model = three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720, apps))
        let window = main("question") { model }.make()
        // Once the window is there to ask in.
        DispatchQueue.main.async { model.confirmation = .useHome(Samples.pixel) }
        return window
    }, isOnScreen: true),
    GalleryScene(name: "main-question-unsaved", make: {
        Samples.setFree(gigabytes: 4)
        let model = three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720))
        let window = main("question") { model }.make()
        DispatchQueue.main.async { model.stop(Samples.pixel) }
        return window
    }, isOnScreen: true),
    main("stopped-phone", then: { $0.pick(segment: 1) }) { three(Samples.pixel, Samples.stopped()) },
    main("starting-clicked") { three(Samples.pixel, Samples.stopped(), operations: ["1": .init(title: tr("Starting"), kind: .start)]) },
    main("starting") { three(Samples.pixel, Samples.starting()) },
    main("starting-fresh") {
        var state = Samples.starting()
        state.life.lostState = true
        return three(Samples.pixel, state)
    },
    main("running-fresh", small) {
        var state = Samples.running(Samples.pixel, Samples.home720)
        state.life.lostState = true
        return three(Samples.pixel, state)
    },
    main("running-low-space") { three(Samples.pixel, Samples.lowOnSpace(Samples.running(Samples.pixel, Samples.home720))) },
    main("running-low-space-small", small) { three(Samples.racing, Samples.lowOnSpace(Samples.running(Samples.racing, Samples.game))) },
    main("running-no-space") { three(Samples.pixel, Samples.lowOnSpace(Samples.running(Samples.pixel, Samples.home720), free: 2_100_000_000)) },
    main("starting-first") { fresh(Samples.pixel, .init(isRunning: true, life: Samples.life(.booting, spawned: 75, adbReady: nil, usual: nil))) },
    main("stopping") {
        three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720), operations: [
            "1": .init(title: tr("Stopping"), kind: .stop, startedAt: Date(timeIntervalSinceNow: -3), cancel: .init()),
        ])
    },
    main("stopping-long") {
        three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720), operations: [
            "1": .init(title: tr("Stopping"), kind: .stop, startedAt: Date(timeIntervalSinceNow: -14), cancel: .init()),
        ])
    },
    main("busy") {
        three(Samples.pixel, Samples.running(Samples.pixel, Samples.home720), operations: [
            "1": .init(title: tr("Installing \("a-rather-long-file-name-of-a-game-1.2.3.xapk")"), startedAt: Date(timeIntervalSinceNow: -71.5)),
        ])
    },
    main("one-long-word") {
        let device = Samples.device(4, "Pneumonoultramicroscopicsilicovolcanoconiosis")
        return three(device, Samples.running(device, Samples.home720))
    },
    main("restoring") {
        AppModel(showing: [Samples.pixel], live: ["1": Samples.running(Samples.pixel, Samples.home720)],
                 results: ["1": tr("Freed \(1240) MB of memory and \(3318) MB of storage")], isRestoring: true)
    },
    main("stopped") { three(Samples.pixel, Samples.stopped()) },
    main("starting-landscape") { three(Samples.racing, Samples.starting(Samples.game)) },
    main("starting-tablet") { three(Samples.tablet, Samples.starting(Samples.homeTablet)) },
    main("stopped-tablet") { three(Samples.tablet, Samples.stopped(Samples.homeTablet)) },
    main("stopped-landscape") { three(Samples.racing, Samples.stopped(Samples.game)) },
    // Between the first start and its first picture.
    main("running-first") { fresh(Samples.pixel, .init(isRunning: true, life: Samples.life(.ready))) },
    main("ended") { three(Samples.pixel, Samples.failed(.died)) },
    .window("main-behind", isInFront: false) { MainView().environmentObject(three(Samples.pixel, Samples.stopped())) },
    main("new") { fresh(Samples.tablet, Samples.new) },
    main("failed") { three(Samples.pixel, Samples.failed()) },
    main("failed-approval") { three(Samples.pixel, Samples.failed(.adbUnavailable)) },
    main("failed-room") { three(Samples.pixel, Samples.withoutRoom(gigabytes: 35)) },
    main("failed-stuck") {
        var state = Samples.failed(.bootTimeout)
        state.isRunning = true
        return three(Samples.pixel, state)
    },
    main("failed-worst", small) { crowd(Samples.failed(.portInUse)) },
    GalleryScene.sheet("main-details") { DeviceDetails(instance: Samples.racing, life: Samples.life(.ready)).background(.background) },
]
