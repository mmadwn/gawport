import AppKit
import GawportCore
import SwiftUI

/// What this app is, who made it, and the licenses of what is inside. The standard panel kept those in a
/// box with colours of its own, too pale to read.
struct AboutView: View {
    @State private var showsLicenses = false

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: Bundle.main.image(forResource: "Gawport") ?? NSApp.applicationIconImage)
                .resizable().frame(width: 128, height: 128).accessibilityHidden(true)
            Text(verbatim: "Gawport").font(.deviceName).accessibilityAddTraits(.isHeader).padding(.top, 8)
            Text("Version \(version)").foregroundStyle(.quiet).monospacedDigit().textSelection(.enabled).padding(.top, 4)
            Text("Android devices in windows of their own. The name joins “gawai”, Indonesian for a device, and “port”.").padding(.top, 20)
            HStack(spacing: 16) {
                link(tr("Website"), "https://mmadwn.github.io/gawport/")
                link(tr("Source Code"), "https://github.com/mmadwn/gawport")
                Button("Licenses") { showsLicenses = true }.textLink()
            }
            .padding(.top, 12)
            Text("Made by Muhammad Ridwan in Indonesia. Android is a trademark of Google LLC. Gawport is not made or endorsed by Google.")
                .font(.callout).foregroundStyle(.quiet).padding(.top, 20)
        }
        .capsuleButtons()
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 28)
        .frame(width: 380)
        .background(.stage)
        .sheet(isPresented: $showsLicenses) { TextSheet(title: tr("Licenses"), text: Self.licenses) }
    }

    private func link(_ title: String, _ address: String) -> some View {
        Button(title) { URL(string: address).map { _ = NSWorkspace.shared.open($0) } }.textLink()
    }

    /// `make-app.sh` collects them.
    static var licenses: String {
        Bundle.main.url(forResource: "Licenses", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "MIT License"
    }
}
