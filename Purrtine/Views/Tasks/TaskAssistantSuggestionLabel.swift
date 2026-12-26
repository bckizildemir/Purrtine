import SwiftUI

/// One button under an assistant question: the task, the suggestion's cats and when it is due.
struct TaskAssistantSuggestionLabel: View {
    let suggestion: TaskAssistantSuggestion

    var body: some View {
        let task = suggestion.task

        HStack(spacing: 12) {
            Image(systemName: task.displayIconName)
                .foregroundStyle(task.isOverdue ? .red : .blue)
                .font(.title3)

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    if suggestion.subtitle.isEmpty == false {
                        Text(suggestion.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if task.dueDisplayText().isEmpty == false {
                        Text(verbatim: "•")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(task.dueDisplayText())
                            .font(.caption)
                            .foregroundStyle(task.isOverdue ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .taskCardSurface(cornerRadius: 14)
    }
}
