import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RideCardBundle: WidgetBundle {
  var body: some Widget {
    RideCardWidget()
  }
}

/// The ride on the lock screen: the next station, the minutes to it, and the
/// line with the bell where the alarm starts.
struct RideCardWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: RideCardAttributes.self) { context in
      RideCardView(state: context.state, old: context.isStale)
    } dynamicIsland: { context in
      let state = context.state
      let color = rideColor(state.dark, at: Int(state.place))
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Text(state.waking ? state.title : state.station)
            .font(.headline)
            .foregroundColor(color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(soonWords(state, old: context.isStale))
            .font(.headline)
            .monospacedDigit()
        }
        DynamicIslandExpandedRegion(.bottom) {
          RideLine(state: state, colors: state.dark, ground: .black)
        }
      } compactLeading: {
        Image(systemName: "bell.fill").foregroundColor(color)
      } compactTrailing: {
        Text(soonWords(state, old: context.isStale)).monospacedDigit()
      } minimal: {
        Image(systemName: "bell.fill").foregroundColor(color)
      }
    }
  }
}

/// Nothing at all when the last word from the train is too old for a number.
func soonWords(_ state: RideCardAttributes.ContentState, old: Bool) -> String {
  if state.waking { return "Wake up" }
  if state.held { return "Held up" }
  guard let minutes = state.minutes, !old else { return "" }
  return "\(minutes) min"
}

func rideColor(_ colors: [UInt32], at index: Int) -> Color {
  guard !colors.isEmpty else { return .orange }
  let value = colors[min(max(index, 0), colors.count - 1)]
  return Color(
    red: Double((value >> 16) & 0xFF) / 255,
    green: Double((value >> 8) & 0xFF) / 255,
    blue: Double(value & 0xFF) / 255)
}

struct RideCardView: View {
  let state: RideCardAttributes.ContentState
  let old: Bool
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let colors = scheme == .dark ? state.dark : state.light
    let soon = state.waking ? "" : soonWords(state, old: old)
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 1) {
          Text(above)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.secondary)
          Text(state.waking ? state.text : state.station)
            .font(.title2.weight(.bold))
            .foregroundColor(rideColor(colors, at: Int(state.place)))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        Spacer(minLength: 12)
        VStack(alignment: .trailing, spacing: 1) {
          if !soon.isEmpty {
            Text(soon)
              .font(.title2.weight(.bold))
              .monospacedDigit()
          }
          Text(state.left)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.secondary)
        }
        .layoutPriority(1)
      }
      RideLine(state: state, colors: colors, ground: ground)
      HStack {
        Text(state.wakesAt)
          .foregroundColor(.secondary)
        Spacer(minLength: 12)
        if let endAt = state.endAt, !old {
          Text("\(state.end) \(endAt, style: .time)")
            .monospacedDigit()
        } else {
          Text(state.end)
        }
      }
      .font(.subheadline.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.7)
    }
    .padding(16)
    .activityBackgroundTint(ground)
    // The card has one size, so the largest letters would only be cut.
    .dynamicTypeSize(...DynamicTypeSize.xLarge)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(state.title). \(state.text)")
  }

  private var ground: Color {
    scheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.14) : .white
  }

  private var above: String {
    if state.waking { return state.title }
    return state.atStation ? "At" : "Next station"
  }
}

/// Every station the same distance apart. The train, the bell and the ring at
/// the end are the three things to find on it.
struct RideLine: View {
  let state: RideCardAttributes.ContentState
  let colors: [UInt32]

  /// The card itself, which shows round the train and the bell.
  let ground: Color

  var body: some View {
    GeometryReader { box in
      let last = max(state.stations - 1, 1)
      let step = (box.size.width - 20) / CGFloat(last)
      let middle = box.size.height / 2
      let place = min(max(state.place, 0), Double(last))
      let x = { (at: Double) -> CGFloat in 10 + CGFloat(at) * step }
      ZStack(alignment: .topLeading) {
        ForEach(0..<last, id: \.self) { leg in
          let done = min(max(place - Double(leg), 0), 1)
          Path { path in
            path.move(to: CGPoint(x: x(Double(leg)), y: middle))
            path.addLine(to: CGPoint(x: x(Double(leg + 1)), y: middle))
          }
          .stroke(rideColor(colors, at: leg).opacity(0.35), lineWidth: 5)
          Path { path in
            path.move(to: CGPoint(x: x(Double(leg)), y: middle))
            path.addLine(to: CGPoint(x: x(Double(leg) + done), y: middle))
          }
          .stroke(rideColor(colors, at: leg), lineWidth: 5)
        }
        // Closer than this they would only be a second line.
        if step >= 12 {
          ForEach(1..<max(last, 1), id: \.self) { station in
            Circle()
              .fill(ground)
              .frame(width: 4, height: 4)
              .position(x: x(Double(station)), y: middle)
          }
        }
        ring(at: x(Double(last)), middle)
        if state.bell > 0 {
          mark(at: x(Double(state.bell)), middle, size: 20) {
            Image(systemName: "bell.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundColor(rideColor(colors, at: state.bell))
          }
        }
        mark(at: x(place), middle, size: 18) {
          Circle()
            .fill(rideColor(colors, at: Int(place)))
            .frame(width: 13, height: 13)
        }
      }
    }
    .frame(height: 22)
  }

  private func ring(at x: CGFloat, _ y: CGFloat) -> some View {
    mark(at: x, y, size: 20) {
      Circle()
        .strokeBorder(rideColor(colors, at: colors.count - 1), lineWidth: 4)
        .frame(width: 17, height: 17)
    }
  }

  private func mark<Inside: View>(
    at x: CGFloat, _ y: CGFloat, size: CGFloat, @ViewBuilder inside: () -> Inside
  ) -> some View {
    ZStack {
      Circle().fill(ground)
      inside()
    }
    .frame(width: size, height: size)
    .position(x: x, y: y)
  }
}
