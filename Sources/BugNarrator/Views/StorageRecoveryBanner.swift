import SwiftUI

struct StorageRecoveryBanner: View {
    let message: String
    var revealInFinder: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "externaldrive.badge.checkmark")
                .foregroundStyle(.secondary)
            if let revealInFinder {
                Button("Reveal in Finder", action: revealInFinder)
            }
        }
            .font(.footnote)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
