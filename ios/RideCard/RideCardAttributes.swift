import ActivityKit
import Foundation

/// What the lock screen card is told about the ride. Compiled into the app,
/// which sends it, and into the card, which draws it.
@available(iOS 16.2, *)
struct RideCardAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var text: String
    var station: String
    var atStation: Bool
    var minutes: Int?
    var held: Bool
    var left: String
    var wakesAt: String
    var end: String
    var endAt: Date?
    var stations: Int
    /// 2.5 is half way from the third station to the fourth.
    var place: Double
    /// -1 with no alarm ahead.
    var bell: Int
    /// The line of each part between two stations, as 0xAARRGGBB.
    var dark: [UInt32]
    var light: [UInt32]
    var waking: Bool
  }
}
