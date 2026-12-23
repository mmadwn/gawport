import GameController

/// Passes gamepad input to whoever is playing. Controllers belong to the app,
/// not to a window, so there is one of these.
@MainActor
final class Gamepads {
    static let shared = Gamepads()

    /// The player in front, if any.
    weak var receiver: PlayerSurface?

    private init() {
        GCController.shouldMonitorBackgroundEvents = false
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Gamepads.shared.listenToAll() }
        }
        listenToAll()
    }

    private func listenToAll() { GCController.controllers().compactMap(\.extendedGamepad).forEach(listen) }

    static var connected: [String] { GCController.controllers().map { $0.vendorName ?? "Gamepad" } }

    private func listen(to pad: GCExtendedGamepad) {
        let buttons: [(GCControllerButtonInput?, String)] = [
            (pad.buttonA, "a"), (pad.buttonB, "b"), (pad.buttonX, "x"), (pad.buttonY, "y"),
            (pad.leftShoulder, "l1"), (pad.rightShoulder, "r1"), (pad.leftTrigger, "l2"), (pad.rightTrigger, "r2"),
            (pad.leftThumbstickButton, "l3"), (pad.rightThumbstickButton, "r3"),
            (pad.dpad.up, "up"), (pad.dpad.down, "down"), (pad.dpad.left, "left"), (pad.dpad.right, "right"),
            (pad.buttonMenu, "menu"), (pad.buttonOptions, "options"), (pad.buttonHome, "home"),
        ]
        for (button, name) in buttons {
            button?.pressedChangedHandler = { [weak self] _, _, isDown in
                MainActor.assumeIsolated { self?.receiver?.gamepadButton(name, down: isDown) }
            }
        }
        let left = pad.leftThumbstick, right = pad.rightThumbstick
        let moved: GCControllerDirectionPadValueChangedHandler = { [weak self] _, _, _ in
            MainActor.assumeIsolated {
                self?.receiver?.input.gamepadSticks(
                    left: (Double(left.xAxis.value), -Double(left.yAxis.value)),
                    right: (Double(right.xAxis.value), -Double(right.yAxis.value)))
            }
        }
        left.valueChangedHandler = moved
        right.valueChangedHandler = moved
    }
}
