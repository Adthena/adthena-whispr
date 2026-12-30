import SwiftUI

// Adthena light blue, #2390B7, from the top of the Adthena triangle.
let adthenaBlue = Color(red: 0x23 / 255, green: 0x90 / 255, blue: 0xB7 / 255)
private let mintInk = Color(red: 0.39, green: 0.96, blue: 0.78)

struct RecordingView: View {
    @ObservedObject var meter: Meter

    var body: some View {
        VStack(spacing: 8) {
            if meter.mode == .listening, !meter.message.isEmpty {
                Text(meter.message).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 14))
            }
            HStack(spacing: 12) {
                switch meter.mode {
                case .listening:
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.42)).frame(width: 8, height: 8)
                    HStack(spacing: 2) {
                        ForEach(meter.bars.indices, id: \.self) { i in
                            Capsule().fill(mintInk).frame(width: 2.5, height: 2 + 22 * meter.bars[i])
                        }
                    }.frame(height: 24)
                    Text(String(format: "%d:%02d", meter.seconds / 60, meter.seconds % 60)).monospacedDigit()
                    Text("≈" + LiveRate.usd(meter.estimate))
                        .font(.callout.monospacedDigit()).foregroundStyle(mintInk)
                case .finishing:
                    ProgressView().controlSize(.small)
                    Text("Transcribing…")
                case .notice, .problem:
                    Image(systemName: meter.mode == .problem ? "exclamationmark.circle" : "info.circle")
                    Text(meter.message).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                case .hidden: EmptyView()
                }
            }.padding(.vertical, 10).padding(.horizontal, 18)
                .background(Color(red: 0.07, green: 0.07, blue: 0.11), in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.16)))
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
        .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
        .padding(12).frame(width: 400, height: 138, alignment: .bottom)
        .environment(\.colorScheme, .dark)
    }
}
