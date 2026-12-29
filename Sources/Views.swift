import SwiftUI

let iris = Color(red: 0.48, green: 0.38, blue: 0.98)
private let mintInk = Color(red: 0.39, green: 0.96, blue: 0.78)

struct Brand: View {
    var body: some View {
        HStack(spacing: 2.3) {
            ForEach([6, 12, 20, 9, 15, 7], id: \.self) { height in
                Capsule().fill(.white).frame(width: 2.5, height: CGFloat(height))
            }
        }
        .frame(width: 36, height: 36)
        .background(LinearGradient(colors: [iris, Color.indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 11))
    }
}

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
