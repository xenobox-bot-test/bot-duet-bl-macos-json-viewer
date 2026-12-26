import SwiftUI

private struct OpenTextKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    var openText: ((String) -> Void)? {
        get { self[OpenTextKey.self] }
        set { self[OpenTextKey.self] = newValue }
    }
}
