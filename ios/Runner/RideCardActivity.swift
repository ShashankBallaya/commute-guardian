import ActivityKit
import Flutter
import UIKit

/// The ride's card on the lock screen, from iOS 16.2.
///
/// BESIDE the notification and never in place of it: that one carries the
/// "I'm awake" button. So every answer to Dart is "no", which means "say it in
/// the notification too", and nothing in here can hold up a ride.
///
/// A file-scope function for the same reason registerThermalChannel is one.
func registerRideCardChannel(with registry: FlutterPluginRegistry) {
  guard let registrar = registry.registrar(forPlugin: "ride_card") else { return }
  let channel = FlutterMethodChannel(
    name: "commute_guardian/ride_card", binaryMessenger: registrar.messenger())
  channel.setMethodCallHandler { call, result in
    if #available(iOS 16.2, *) {
      switch call.method {
      case "show":
        if let card = call.arguments as? [String: Any] {
          RideCardActivity.shared.show(card)
        }
      case "end":
        RideCardActivity.shared.end()
      default:
        result(FlutterMethodNotImplemented)
        return
      }
    }
    result("no")
  }
}

@available(iOS 16.2, *)
final class RideCardActivity {
  static let shared = RideCardActivity()

  /// The rider swiped this ride's card away. It stays away.
  private var refused = false
  private var current: Activity<RideCardAttributes>?

  func show(_ card: [String: Any]) {
    guard !refused, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    // A process iOS woke again finds the card that the last one left.
    let activity = current ?? Activity<RideCardAttributes>.activities.first
    let content = ActivityContent(
      state: state(from: card),
      // Without word from the train for this long, the card drops its minutes.
      staleDate: Date().addingTimeInterval(5 * 60))
    if let activity = activity {
      current = activity
      if activity.activityState == .dismissed {
        refused = true
        return
      }
      if activity.activityState != .ended {
        Task { await activity.update(content) }
        return
      }
    }
    // iOS starts a card only for an app that is on the screen, which it is when
    // a ride starts.
    guard UIApplication.shared.applicationState != .background else { return }
    current = try? Activity.request(
      attributes: RideCardAttributes(), content: content, pushType: nil)
  }

  func end() {
    refused = false
    current = nil
    for activity in Activity<RideCardAttributes>.activities {
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
  }

  private func state(from card: [String: Any]) -> RideCardAttributes.ContentState {
    func colors(_ key: String) -> [UInt32] {
      (card[key] as? String ?? "").split(separator: ",").compactMap { UInt32($0) }
    }
    func words(_ key: String) -> String { card[key] as? String ?? "" }
    func yes(_ key: String) -> Bool { card[key] as? Bool ?? false }
    let endAt = (card["endAt"] as? NSNumber)?.doubleValue
    return RideCardAttributes.ContentState(
      title: words("title"),
      text: words("text"),
      station: words("station"),
      atStation: yes("atStation"),
      minutes: (card["minutes"] as? NSNumber)?.intValue,
      held: yes("held"),
      left: words("left"),
      wakesAt: words("wakesAt"),
      end: words("end"),
      endAt: endAt.map { Date(timeIntervalSince1970: $0 / 1000) },
      stations: (card["stations"] as? NSNumber)?.intValue ?? 2,
      place: (card["place"] as? NSNumber)?.doubleValue ?? 0,
      bell: (card["bell"] as? NSNumber)?.intValue ?? -1,
      dark: colors("dark"),
      light: colors("light"),
      waking: yes("waking"))
  }
}
