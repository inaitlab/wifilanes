import SwiftUI

struct RecommendationCard: View {
    var recommendation: Recommendation
    var onCompare: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RECOMMENDATION")
                .font(.caption.weight(.semibold))
                .kerning(0.5)
                .foregroundStyle(.blue)
            Text(recommendation.headline)
                .font(.system(size: 15, weight: .bold))
            Text(recommendation.reason)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Compare channels", action: onCompare)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .padding(.top, 2)
        }
        .card(tint: .blue)
    }
}

#Preview {
    let m = Monitor.preview()
    RecommendationCard(recommendation: m.analysis!.recommendation!) {}
        .padding()
        .frame(width: 380)
}
