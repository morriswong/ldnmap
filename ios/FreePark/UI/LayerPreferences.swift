import Foundation

/// Remembers the Layers sheet's two switches between launches. Small enough for UserDefaults.
struct LayerPreferences {
    private let defaults: UserDefaults
    private let parkingKey = "layers.showsParking"
    private let congestionKey = "layers.showsCongestion"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Both default to on, matching AppModel's own defaults for a first launch.
    var showsParking: Bool {
        get { defaults.object(forKey: parkingKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: parkingKey) }
    }
    var showsCongestion: Bool {
        get { defaults.object(forKey: congestionKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: congestionKey) }
    }
}
