import SwiftUI

struct MetricTile: View {
    var label: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }
}

#Preview {
    HStack {
        MetricTile(label: "Band", value: "5 GHz")
        MetricTile(label: "Channel", value: "36 · 80 MHz")
        MetricTile(label: "SNR", value: "34 dB")
    }
    .padding()
    .frame(width: 380)
}
