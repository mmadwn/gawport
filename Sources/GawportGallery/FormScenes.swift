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
    form("hardware") { InstanceForm(instance: Samples.racing) },
    form("hardware-worst", disk: { Samples.write(odd, refreshRate: 90) }) { InstanceForm(instance: odd) },
    form("rename") { NameForm(title: tr("Rename \("Pixel")"), label: tr("Name"), action: tr("Rename"), text: "Pixel") { _ in } },
    form("rename-worst") {
        NameForm(title: tr("Rename \(Samples.longName)"), label: tr("Name"), action: tr("Rename"), text: Samples.longName) { _ in }
    },
    form("duplicate") {
        NameForm(title: tr("Duplicate \("Pixel")"), label: tr("Name"), action: tr("Duplicate"),
                 note: tr("The copy has the same apps and accounts. Snapshots are not copied."), text: tr("\("Pixel") copy")) { _ in }
    },
    form("snapshot") {
        NameForm(title: tr("Save a snapshot of \("Pixel")"), label: tr("Snapshot name"), action: tr("Save"),
                 note: tr("Letters, digits, dots, dashes and underscores. You can boot from it later.")) { _ in }
    },
]
