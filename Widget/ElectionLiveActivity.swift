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
                    IslandFocusView(st: st)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Escrutado").font(.caption2).foregroundStyle(.secondary)
                        Text(pctShort(st.counted)).font(.title3.bold()).monospacedDigit()
                        if let t = st.turnout {
                            Text("Part. \(pctShort(t))").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title).font(.caption).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        PartiesRow(parties: Array(st.parties.prefix(5)), metric: st.metric, focus: st.focusParty?.a)
                        CompactSeatBar(parties: st.parties, total: st.seats, majority: context.attributes.majority)
                            .frame(height: 8)
                        Text("Mayoría absoluta: \(context.attributes.majority)")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                IslandCompactLeading(st: st)
            } compactTrailing: {
                IslandCompactTrailing(st: st)
            } minimal: {
                IslandMinimal(st: st)
            }
            .keylineTint(Color(hex: st.focusParty?.c))
        }
    }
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
                PartiesRow(parties: Array(state.parties.prefix(5)), metric: state.metric, focus: state.focusParty?.a)
            }
            CompactSeatBar(parties: state.parties, total: state.seats, majority: attributes.majority)
                .frame(height: 8)
        }
        .padding(14)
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
