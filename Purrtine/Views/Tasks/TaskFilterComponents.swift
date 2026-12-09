import SwiftUI

// MARK: - Filter Chip Component
struct FilterChip: View {
    let filter: CareTaskFilter
    let isSelected: Bool
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(filter.displayName)
                    .font(.subheadline)
                    .fontWeight(.medium)

                if count > 0 {
                    Text(count, format: .number)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(isSelected ? filter.color : Color(UIColor.secondarySystemGroupedBackground))
            )
            .foregroundColor(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Filter Section View
struct TaskFilterSection: View {
    let filters: [CareTaskFilter]
    let selectedFilter: CareTaskFilter
    let getTaskCount: (CareTaskFilter) -> Int
    let onFilterSelected: (CareTaskFilter) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(filters, id: \.self) { filter in
                    FilterChip(
                        filter: filter,
                        isSelected: selectedFilter == filter,
                        count: getTaskCount(filter)
                    ) {
                        onFilterSelected(filter)
                    }
                }
            }
            .padding(.horizontal)
        }
        .padding(.bottom, 4)
    }
}
