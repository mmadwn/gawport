import AppKit
@testable import GawportApp
import GawportCore
import SwiftUI

@MainActor let brandScenes = [GalleryScene.sheet("brand") { BrandBoard() }, .sheet("sample-apps") { SampleApps() }]

/// What the sample devices have installed, read the way the app reads it.
private struct SampleApps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach([Samples.apps, Samples.fortyApps], id: \.count) { apps in
                let _ = Samples.keep(apps, of: Samples.pixel)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(92)), count: 10), spacing: 18) {
                    ForEach(GuestApps.lastSeen(Samples.pixel)) { app in
                        VStack {
                            if let icon = GuestApps.icon(of: app, on: Samples.pixel).flatMap(NSImage.init(contentsOf:)) {
                                Image(nsImage: icon).resizable().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)).frame(width: 52, height: 52)
                            } else {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.portEdge, style: StrokeStyle(dash: [4])).frame(width: 52, height: 52)
                            }
                            Text(verbatim: app.name).font(.callout).lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(30).frame(width: 1080).background(.stage)
    }
}

/// Every part of the brand system in every state. The words are for whoever reviews it.
private struct BrandBoard: View {
    @Environment(\.colorScheme) private var scheme
    private static let states: [(String, PortState)] = [
        ("stopped", .stopped), ("starting, 10%", .filling(0.1)), ("30%", .filling(0.3)), ("72%", .filling(0.72)), ("running", .running), ("failed", .failed),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 44) {
            part("Port as a mark, 22 × 9") {
                HStack(spacing: 36) {
                    ForEach(Self.states, id: \.0) { name, state in
                        HStack(spacing: 8) { Port(state: state); note(name) }
                    }
                    HStack(spacing: 8) { Port(state: .running, light: .alarm); note("recording") }
                }
            }
            part("The same without colour") {
                if let picture = withoutColour(HStack(spacing: 36) { ForEach(Self.states, id: \.0) { Port(state: $0.1) } }.padding(12)) {
                    Image(nsImage: picture).padding(-12)
                }
            }
            if #available(macOS 14, *) {
                part("On a selected row") {
                    HStack(spacing: 36) { ForEach(Self.states, id: \.0) { Port(state: $0.1) } }
                        .environment(\.backgroundProminence, .increased)
                        .padding(12).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            part("Port at the size of a stage and of a download") {
                Grid(alignment: .leading, horizontalSpacing: 40, verticalSpacing: 26) {
                    ForEach(Array(stride(from: 0, to: Self.states.count, by: 2)), id: \.self) { i in
                        GridRow {
                            ForEach(Self.states[i..<i + 2], id: \.0) { name, state in
                                HStack(spacing: 16) { Port(state: state, size: CGSize(width: 380, height: Metrics.portStage)); note(name).frame(width: 90, alignment: .leading) }
                            }
                        }
                    }
                }
            }
            part("Device") {
                HStack(alignment: .bottom, spacing: 34) {
                    device("running", Samples.home720, .running)
                    device("starting", Samples.home720, .filling(0.3))
                    device("stopped", Samples.home720, .stopped)
                    device("failed", Samples.home720, .failed)
                    device("new, never started", nil, .stopped)
                }
                HStack(alignment: .bottom, spacing: 34) {
                    device("running", Samples.game, .running)
                    device("stopped", Samples.game, .stopped)
                }
            }
            part("Screens in a list") {
                HStack(spacing: 26) {
                    ForEach([Samples.home720, Samples.game, Samples.homeTablet], id: \.self) { picture in
                        ForEach([ScreenLight.on, .waking, .off], id: \.self) { DeviceScreen(panel: picture.size, picture: picture, light: $0).frame(width: 44, height: 40) }
                    }
                    DeviceScreen(panel: CGSize(width: 720, height: 1600), picture: nil).frame(width: 44, height: 40)
                }
            }
            HStack(alignment: .top, spacing: 70) {
                part("Type") {
                    Text(verbatim: "Pixel of the living room").font(.deviceName)
                    Text(verbatim: "Your first device").font(.screenTitle)
                    Text(verbatim: "1.96 GB · 6 min").font(.largeNumber)
                    Text(verbatim: "Everything else is SF Pro at the system's sizes.")
                    Text(verbatim: "Live, as text").foregroundStyle(.live)
                    Text(verbatim: "Failed, as text").foregroundStyle(.alarm)
                }
                part("Buttons") {
                    HStack { Button { } label: { Text(verbatim: "Start") }.primaryAction(); Button { } label: { Text(verbatim: "Stop") } }
                    HStack { Button { } label: { Text(verbatim: "Start") }.primaryAction(); Button { } label: { Text(verbatim: "Stop") } }.controlSize(.large)
                    Button { } label: { Text(verbatim: "Start") }.primaryAction().disabled(true)
                }
                part("Colours") {
                    Grid(alignment: .leading, verticalSpacing: 6) {
                        colour("live", .live); colour("liveFill", .liveFill); colour("action", .action); colour("alarm", .alarm)
                        colour("portEdge", .portEdge); colour("screenOff", .screenOff); colour("stage", .stage)
                    }
                }
            }
        }
        .padding(44)
        .frame(width: 1180, alignment: .leading)
        .background(.stage)
    }

    /// Drawn in grey for real: a colour filter needs a screen.
    private func withoutColour(_ view: some View) -> NSImage? {
        let renderer = ImageRenderer(content: view.background(.stage).environment(\.colorScheme, scheme))
        renderer.scale = 2
        guard let picture = renderer.cgImage,
              let grey = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let area = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        grey.draw(picture, in: area)
        return grey.makeImage().map { NSImage(cgImage: $0, size: CGSize(width: area.width / 2, height: area.height / 2)) }
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(verbatim: title).font(.headline)
            content()
        }
    }

    private func note(_ text: String) -> some View { Text(verbatim: text).font(.callout).foregroundStyle(.secondary) }

    private func device(_ name: String, _ picture: NSImage?, _ state: PortState) -> some View {
        let panel = picture?.size ?? CGSize(width: 720, height: 1600)
        return VStack(spacing: 22) {
            DeviceFrame(panel: panel, picture: picture, state: state).frame(height: panel.width > panel.height ? 200 : 330)
            note(name)
        }
    }

    private func colour(_ name: String, _ colour: Color) -> some View {
        GridRow {
            Capsule().fill(colour).overlay(Capsule().strokeBorder(.ring)).frame(width: 44, height: 18)
            note(name)
        }
    }
}
