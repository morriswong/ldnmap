import ActivityKit
import Foundation

/// The Lock Screen and Dynamic Island countdown.
struct ParkedActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable { var car: ParkedCar }
}

enum ParkedLink {
    static let car = URL(string: "canpark://car")!
    static let park = URL(string: "canpark://park")!
    static let find = URL(string: "canpark://find")!
}
