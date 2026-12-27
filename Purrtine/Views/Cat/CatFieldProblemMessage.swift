import SwiftUI

/// Says, near a field of the cat form, why the cat cannot be saved with what the field shows.
/// The message is announced to VoiceOver when it appears, because it is not an alert.
struct CatFieldProblemMessage: View {
    let message: LocalizedStringResource

    var body: some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .task {
            AccessibilityNotification.Announcement(String(localized: message)).post()
        }
    }
}
