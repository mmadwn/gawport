import AppKit
@testable import GawportApp
@testable import GawportCore
import SwiftUI

@MainActor
private func form(_ name: String, disk: @escaping () -> Void = {}, _ view: @escaping () -> some View) -> GalleryScene {
    .sheet("form-" + name) {
        let _ = disk()
        view().environmentObject(AppModel(showing: [Samples.pixel, Samples.racing, Samples.tablet]))
    }
}

/// Numbers that no preset has, so both parts of the form are open.
@MainActor private let odd = Samples.device(4, Samples.longName, 1337, 2999, cores: 7, memoryMB: 12345)

@MainActor let formScenes = [
    form("create") { InstanceForm(instance: nil) },
    form("create-advanced") { InstanceForm(instance: nil, showsAdvanced: true) },
    form("create-little-room", disk: { Samples.setFree(gigabytes: 12) }) { InstanceForm(instance: nil) },
    form("create-no-room", disk: { Samples.setFree(gigabytes: 4) }) { InstanceForm(instance: nil) },
    // Another engine makes the disks itself.
    form("create-later-engine", disk: { Samples.setFree(gigabytes: 15); Samples.fillSdk(engine: "37.4.1") }) { InstanceForm(instance: nil) },
    form("create-many-androids", disk: { Samples.fillSdk(images: ["android-37.2/google_apis_playstore", "android-37.0/google_apis_playstore", "android-36.1/google_apis"]) }) {
        InstanceForm(instance: nil)
    },
    form("hardware") { InstanceForm(instance: Samples.racing) },
    form("hardware-worst", disk: { Samples.write(odd, refreshRate: 90) }) { InstanceForm(instance: odd) },
    form("rename") { NameForm(title: tr("Rename \("Pixel")"), label: tr("Name"), action: tr("Rename"), text: "Pixel") { _ in } },
    form("rename-worst") {
        NameForm(title: tr("Rename \(Samples.longName)"), label: tr("Name"), action: tr("Rename"), text: Samples.longName) { _ in }
    },
    form("duplicate") {
        NameForm(title: tr("Duplicate \("Pixel")"), label: tr("Name"), action: tr("Duplicate"),
                 note: tr("The copy has the same apps and accounts, but no snapshots."), text: tr("\("Pixel") copy")) { _ in }
    },
    form("snapshot") {
        NameForm(title: tr("Save a snapshot of \("Pixel")"), label: tr("Snapshot name"), action: tr("Save"),
                 note: tr("Use letters, digits, dots, dashes and underscores. You can start the device from it later.")) { _ in }
    },
]
