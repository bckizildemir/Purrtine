import SwiftUI

struct StoreUnavailableView: View {
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(.errorDataLoad)
            } icon: {
                Image(systemName: "externaldrive.badge.exclamationmark")
            }
        } actions: {
            Button(.actionRetry, action: retry)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("storeUnavailable.retry")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("storeUnavailable")
    }
}

#if DEBUG
#Preview {
    StoreUnavailableView(retry: {})
}
#endif
