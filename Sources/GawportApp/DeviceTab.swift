import GawportCore
import GawportGRPC
import SwiftUI

/// The tab "Device": what it shares with the Mac, and the parts of it around its screen. Most act on a running guest; the
/// camera and the microphone are chosen for the next start.
struct DeviceTab: View {
    @EnvironmentObject private var model: AppModel
    let instance: Instance
    let isReady: Bool

    @State private var place = ""
    @State private var battery = 100.0
    @State private var isCharging = true
    @State private var isAirplane = false
    @State private var proxy = ""
    @State private var isRoot = false
    @State private var note: Note?
    @State var showsTesting = false

    private struct Note: Equatable {
        var text: String
        var isFailure = false
    }

    private var allowsRoot: Bool { SystemImage(id: instance.systemImage)?.allowsRoot == true }

    var body: some View {
        Form {
            if let note {
                Label(note.text, systemImage: note.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .foregroundStyle(note.isFailure ? .alarm : .quiet)
            } else if !isReady {
                Text("Location, battery, network and motion can be changed while the device is running.").foregroundStyle(.quiet)
            }
            Section("Sharing") {
                Toggle("Show notifications on this Mac", isOn: Binding { instance.forwardsNotifications == true } set: {
                    model.setForwarding(instance, $0)
                })
                Toggle("Shared folder", isOn: Binding { instance.sharesFolder == true } set: { model.setSharing(instance, $0) })
                if instance.sharesFolder == true {
                    LabeledContent("In Android it is called “Gawport Shared”") {
                        Button("Show in Finder") { model.showSharedFolder(of: instance) }
                    }
                }
            }
            Section {
                Toggle("Use this Mac's camera", isOn: Binding { instance.usesMacCamera == true } set: { isOn in
                    model.change(instance) { $0.usesMacCamera = isOn }
                })
                Toggle("Use this Mac's microphone", isOn: Binding { instance.usesMacMicrophone == true } set: { isOn in
                    model.change(instance) { $0.usesMacMicrophone = isOn }
                })
            } header: {
                Text("Camera and Microphone")
            } footer: {
                FormNote(tr("Changes apply the next time the device starts, and macOS asks for permission the first time. With the microphone off, Android records silence, but macOS may still show the microphone as in use."))
            }
            Group {
                Section("Location") {
                    HStack {
                        TextField("Coordinates", text: $place, prompt: Text(verbatim: "-6.2088, 106.8456")).onSubmit(setPlace)
                        Button("Set", action: setPlace).disabled(place.isEmpty)
                    }
                }
                Section("Battery") {
                    Slider(value: $battery, in: 0...100) { Text("Level · \(Int(battery))%").monospacedDigit() } onEditingChanged: {
                        if !$0 { setBattery(isCharging) }
                    }
                    .tint(.action)
                    Toggle("Charging", isOn: Binding { isCharging } set: { isOn in
                        isCharging = isOn
                        setBattery(isOn)
                    })
                }
            }
            .disabled(!isReady)
            // For people who make apps, so it is there without being in everyone's way.
            Section {
                MoreRows(title: tr("For testing"), isOpen: $showsTesting)
                if showsTesting {
                    Toggle("Airplane mode", isOn: Binding { isAirplane } set: { isOn in
                        isAirplane = isOn
                        act(isOn ? tr("Airplane mode is on") : tr("Airplane mode is off")) { try Actions.setAirplaneMode(instance, isOn) }
                    })
                    .disabled(!isReady)
                    HStack {
                        TextField("Proxy", text: $proxy, prompt: Text(verbatim: "192.168.1.10:8080")).onSubmit(setProxy)
                        Button("Set", action: setProxy)
                    }
                    .disabled(!isReady)
                    LabeledContent("Shake the device") { Button("Shake") { talk(tr("Shaken")) { try await $0.shake() } } }.disabled(!isReady)
                    if allowsRoot {
                        Toggle("Root access for adb", isOn: Binding { isRoot } set: { isOn in
                            isRoot = isOn
                            act(isOn ? tr("adb has root access") : tr("adb has no root access")) { try Actions.setRoot(instance, isOn) }
                        })
                        .disabled(!isReady)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.brandSwitch)
        .scrollContentBackground(.hidden)
        // The form keeps its rows away from its edges, and everything else here lines up with them.
        .padding(.horizontal, -20)
        .task(id: "\(instance.id)\(isReady)") { await load() }
    }

    /// Shows what the guest has now, so nothing here is a guess.
    private func load() async {
        note = nil
        guard isReady else { return }
        let instance = instance
        if let state = try? await offMain({
            (airplane: try Actions.airplaneMode(instance), proxy: try Actions.proxy(instance), root: try Actions.isRootShell(instance))
        }) {
            (isAirplane, proxy, isRoot) = (state.airplane, state.proxy ?? "", state.root)
        }
        if let now = try? await EmulatorLink.use(instance, { try await $0.battery() }) {
            battery = Double(now.level)
            isCharging = now.isCharging
        }
    }

    private func setPlace() {
        do {
            let place = try Coordinate(place)
            talk(tr("Location set")) { try await $0.setLocation(place) }
        } catch { note = Note(text: error.localizedDescription, isFailure: true) }
    }

    private func setBattery(_ isCharging: Bool) {
        let wanted = EmulatorLink.Battery(level: Int(battery), isCharging: isCharging)
        talk(nil) { try await $0.setBattery(wanted) }
    }

    private func setProxy() {
        let proxy = proxy.trimmingCharacters(in: .whitespaces)
        act(proxy.isEmpty ? tr("No proxy") : tr("Proxy set")) { try Actions.setProxy(instance, proxy.isEmpty ? nil : proxy) }
    }

    /// Runs an adb command, then says how it went and shows the guest's state.
    private func act(_ done: String, _ work: @escaping @Sendable () throws -> Void) {
        Task {
            do {
                try await offMain(work)
                note = Note(text: done)
            } catch {
                await load()
                note = Note(text: error.localizedDescription, isFailure: true)
            }
        }
    }

    private func talk(_ done: String?, _ work: @escaping (EmulatorLink) async throws -> Void) {
        Task {
            do {
                try await EmulatorLink.use(instance, work)
                note = done.map { Note(text: $0) }
            } catch { note = Note(text: error.localizedDescription, isFailure: true) }
        }
    }
}
