import ActivityKit
import SwiftUI
import WidgetKit

@main
struct EleccionesWidgetBundle: WidgetBundle {
    var body: some Widget {
        ElectionLiveActivity()
    }
}

struct ElectionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ElectionActivityAttributes.self) { context in
            LockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.8))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let st = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Escrutado").font(.caption2).foregroundStyle(.secondary)
                        Text(pctShort(st.counted)).font(.title3.bold()).monospacedDigit()
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Mayoría").font(.caption2).foregroundStyle(.secondary)
                        Text("\(context.attributes.majority)").font(.title3.bold()).monospacedDigit()
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title).font(.caption).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        PartiesRow(parties: Array(st.parties.prefix(5)))
                        CompactSeatBar(parties: st.parties, total: st.seats, majority: context.attributes.majority)
                            .frame(height: 8)
                    }
                }
            } compactLeading: {
                if let p = st.parties.first {
                    HStack(spacing: 4) {
                        Circle().fill(Color(hex: p.c)).frame(width: 8, height: 8)
                        Text(st.parties.contains { $0.s > 0 } ? "\(p.a) \(p.s)" : p.a)
                            .font(.caption2.bold()).lineLimit(1)
                    }
                } else {
                    Image(systemName: "checkmark.seal")
                }
            } compactTrailing: {
                Text("\(Int(st.counted))%").font(.caption2.bold()).monospacedDigit()
            } minimal: {
                Text("\(Int(st.counted))").font(.caption2.bold())
            }
            .keylineTint(Color(hex: st.parties.first?.c))
        }
    }
}

private func pctShort(_ v: Double) -> String {
    String(format: "%.1f %%", v).replacingOccurrences(of: ".", with: ",")
}

struct LockScreenView: View {
    let attributes: ElectionActivityAttributes
    let state: ElectionActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(attributes.title).font(.subheadline.bold()).foregroundStyle(.white)
                if state.sim {
                    Text("SIMULACIÓN").font(.caption2.bold()).foregroundStyle(.purple)
                }
                Spacer()
                Text(Date(timeIntervalSince1970: state.updated), style: .time)
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(pctShort(state.counted)).font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit().foregroundStyle(.white)
                    Text("escrutado").font(.caption2).foregroundStyle(.white.opacity(0.7))
                    if let t = state.turnout {
                        Text("Part. \(pctShort(t))").font(.caption2).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: 92, alignment: .leading)
                PartiesRow(parties: Array(state.parties.prefix(5)))
            }
            CompactSeatBar(parties: state.parties, total: state.seats, majority: attributes.majority)
                .frame(height: 8)
        }
        .padding(14)
    }
}

struct PartiesRow: View {
    let parties: [CompactParty]

    var body: some View {
        let showSeats = parties.contains { $0.s > 0 }
        HStack(spacing: 6) {
            ForEach(parties, id: \.a) { p in
                VStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: p.c)).frame(height: 3)
                    Text(p.a).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(.white.opacity(0.85))
                    Text(showSeats ? "\(p.s)" : pctShort(p.p))
                        .font(.system(size: showSeats ? 17 : 12, weight: .bold, design: .rounded))
                        .monospacedDigit().foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct CompactSeatBar: View {
    let parties: [CompactParty]
    let total: Int
    let majority: Int

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                HStack(spacing: 0) {
                    ForEach(parties.filter { $0.s > 0 }, id: \.a) { p in
                        Rectangle().fill(Color(hex: p.c))
                            .frame(width: g.size.width * CGFloat(p.s) / CGFloat(max(total, 1)))
                    }
                }
                .clipShape(Capsule())
                Rectangle().fill(Color.white)
                    .frame(width: 2)
                    .offset(x: g.size.width * CGFloat(majority) / CGFloat(max(total, 1)) - 1)
            }
        }
    }
}
