import Foundation
import GRPC
import GawportCore
import SwiftProtobuf

/// The parts of the phone that are not its screen.
extension EmulatorLink {
    /// Connects just for `work`.
    public static func use<T>(_ instance: Instance, _ work: (EmulatorLink) async throws -> T) async throws -> T {
        guard let access = Engine.grpcAccess(instance) else { throw GawportError.failed(tr("\(instance.name) is not running.")) }
        let link = EmulatorLink(access)
        defer { link.shutdown() }
        return try await work(link)
    }

    public func setLocation(_ place: Coordinate) async throws {
        var state = Android_Emulation_Control_GpsState()
        (state.latitude, state.longitude, state.satellites) = (place.latitude, place.longitude, 12)
        _ = try await client.setGps(state).response.get()
    }

    public struct Battery: Equatable, Sendable {
        /// Percent.
        public var level: Int
        public var isCharging: Bool

        public init(level: Int, isCharging: Bool) { (self.level, self.isCharging) = (level, isCharging) }
    }

    public func battery() async throws -> Battery {
        let state = try await client.getBattery(Google_Protobuf_Empty()).response.get()
        return Battery(level: Int(state.chargeLevel), isCharging: state.charger != .none)
    }

    public func setBattery(_ battery: Battery) async throws {
        guard (0...100).contains(battery.level) else { throw GawportError.failed(tr("A battery holds 0 to 100 percent.")) }
        var state = Android_Emulation_Control_BatteryState()
        (state.hasBattery_p, state.isPresent, state.health) = (true, true, .good)
        state.chargeLevel = Int32(battery.level)
        state.charger = battery.isCharging ? .ac : .none
        state.status = !battery.isCharging ? .discharging : battery.level == 100 ? .full : .charging
        _ = try await client.setBattery(state).response.get()
    }

    /// Swings the phone from side to side for about a second.
    public func shake() async throws {
        for turn in 0..<14 {
            let push: Float = turn % 2 == 0 ? 25 : -25
            try await accelerate(push, 9.81, push / 2)
            try await Task.sleep(for: .milliseconds(70))
        }
        try await accelerate(0, 9.81, 0)
    }

    /// Meters per second squared along the phone's width, height and depth.
    private func accelerate(_ x: Float, _ y: Float, _ z: Float) async throws {
        var value = Android_Emulation_Control_SensorValue()
        value.target = .acceleration
        value.value.data = [x, y, z]
        _ = try await client.setSensor(value).response.get()
    }
}
