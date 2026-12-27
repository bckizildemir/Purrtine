import SwiftUI

/// Says, under the age field, why the cat cannot be saved with this age.
/// The message is announced to VoiceOver when it appears, because it is not an alert.
struct CatAgeProblemMessage: View {
    var body: some View {
        Label {
            Text(.catAddAgeOutOfRange)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("catForm.ageProblem")
        .task {
            AccessibilityNotification.Announcement(String(localized: .catAddAgeOutOfRange)).post()
        }
    }
}
