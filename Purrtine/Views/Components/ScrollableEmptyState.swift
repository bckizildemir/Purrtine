import SwiftUI

/// Hosts an empty state in a scroll view of its own: centred when it fits, scrollable when large text makes
/// it taller than the screen. The navigation bar and its search field then follow this scroll view, as they
/// follow the screen's list when there is content, and the empty state is never squeezed to fit.
///
/// History froze (a SwiftUI layout loop with the search bar, during the navigation push) with a
/// `ContentUnavailableView` placed straight in a stack at accessibility text sizes; hosted like this, the
/// view always gets its full ideal height.
struct ScrollableEmptyState<Content: View>: View {
    @State private var viewportHeight: CGFloat = 0

    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, minHeight: viewportHeight)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            viewportHeight = height
        }
    }
}
