import SwiftUI

/// Orange warning when neighbors overlap the current channel, green "clear" state otherwise.
struct InterferenceCard: View {
    var current: ChannelOption

    var body: some View {
        if let strongest = current.strongest {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.system(size: 15, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .fontWeight(.semibold)
                    Text("Strongest: \(strongest.name) · \(ChannelScorer.format(dBm: strongest.averageRSSI)) on ch \(strongest.channel.number) (\(strongest.channel.width.label))")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
            .card(tint: .orange)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(.green)
                    .font(.system(size: 15, weight: .semibold))
                Text("Channel is clear")
                    .font(.callout.weight(.semibold))
            }
            .card(tint: .green)
        }
    }

    private var title: String {
        let n = current.overlapping.count
        return n == 1 ? "1 network overlaps your channel" : "\(n) networks overlap your channel"
    }
}

#Preview {
    let m = Monitor.preview()
    InterferenceCard(current: m.analysis!.current!)
        .padding()
        .frame(width: 380)
}
