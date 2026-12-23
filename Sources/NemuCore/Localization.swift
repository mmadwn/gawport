import Foundation

/// Text for people, in the language of the app. Outside the app bundle, as in
/// tests, it stays as written.
public func tr(_ text: String.LocalizationValue) -> String { String(localized: text) }
