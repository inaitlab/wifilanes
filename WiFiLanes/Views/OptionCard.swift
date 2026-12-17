import SwiftUI

struct OptionCard: View {
    var option: ChannelOption
    var isTopPick: Bool

    /// Current channel is highlighted orange when it scores poorly.
    private var warn: Bool { option.isCurrent && option.score < 70 }
    private var accent: Color { isTopPick ? .recommended : warn ? .orange : .gray }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(option.channel.label)
                    .font(.system(size: 14, weight: .bold))
                if option.isCurrent {
                    Text("CURRENT")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(warn ? .orange : .secondary)
                }
                Spacer()
                Text("Score \(option.score)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isTopPick ? Color.recommended : warn ? .orange : .secondary)
                    .monospacedDigit()
            }
            ProgressView(value: Double(option.score), total: 100)
                .progressViewStyle(ScoreBarStyle(color: accent, track: warn ? .orange.opacity(0.25) : .secondary.opacity(0.2)))
            Text(option.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(warn ? Color.orange.opacity(0.09) : .clear, in: .rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isTopPick ? Color.recommended : warn ? .orange.opacity(0.35) : Color(nsColor: .separatorColor),
                              lineWidth: isTopPick ? 2 : 1)
        )
        .accessibilityElement(children: .combine)
    }
}

private struct ScoreBarStyle: ProgressViewStyle {
    var color: Color
    var track: Color

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(color)
                    .frame(width: geo.size.width * (configuration.fractionCompleted ?? 0))
            }
        }
        .frame(height: 6)
    }
}

#Preview {
    let a = Monitor.preview().analysis!
    VStack {
        OptionCard(option: a.options[0], isTopPick: true)
        OptionCard(option: a.current!, isTopPick: false)
    }
    .padding()
    .frame(width: 290)
}
