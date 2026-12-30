import Foundation

/// Remembers the map's switches between launches. Small enough for UserDefaults.
struct LayerPreferences {
    private let defaults: UserDefaults
    private let parkingKey = "layers.showsParking"
    private let congestionKey = "layers.showsCongestion"
    private let ulezKey = "layers.showsULEZ"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// All default to on, matching AppModel's own defaults for a first launch.
    var showsParking: Bool {
        get { defaults.object(forKey: parkingKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: parkingKey) }
    }
    var showsCongestion: Bool {
        get { defaults.object(forKey: congestionKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: congestionKey) }
    }
    var showsULEZ: Bool {
        get { defaults.object(forKey: ulezKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: ulezKey) }
    }
}
