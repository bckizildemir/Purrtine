import SwiftData
import SwiftUI

// Type alias to resolve conflict with Swift's built-in Task
typealias CatTask = Purrtine.CareTask

struct HistoryView: View {
  @Environment(\.navigationRouter) private var navigationRouter

  @Query private var allTasks: [CatTask]
  // Completions come straight from the store, already sorted newest-first by when the care was done
  // (`completedAt`), instead of faulting every task's completions into memory and sorting them by hand.
  @Query(sort: \CareTaskCompletion.completedAt, order: .reverse)
  private var allCompletions: [CareTaskCompletion]
  @State private var searchText = ""

  @Binding var selectedTab: AppTab

  private var scopedTask: CatTask? {
    guard let selectedHistoryTaskId = navigationRouter.selectedHistoryTaskId else { return nil }
    return allTasks.first { $0.id == selectedHistoryTaskId }
  }

  private func scopedCompletions(for scopedTask: CatTask?) -> [CareTaskCompletion] {
    guard let scopedTask else { return allCompletions }
    return allCompletions.filter { $0.task?.id == scopedTask.id }
  }

  var body: some View {
    // Derive once per render and reuse across the header, state, and list.
    let scopedTask = scopedTask
    let scopedCompletions = scopedCompletions(for: scopedTask)
    let fallbackCutoff = HistoryCatFallbackCutoff().date
    let filteredCompletions = HistoryPresentation.filteredCompletions(
      from: scopedCompletions,
      query: searchText,
      fallbackCutoff: fallbackCutoff
    )
    let presentationState = HistoryPresentation.state(
      taskCount: allTasks.count,
      completions: scopedCompletions,
      searchText: searchText,
      isTaskScoped: scopedTask != nil,
      fallbackCutoff: fallbackCutoff
    )

    return ZStack {
      Theme.backgroundGrouped.ignoresSafeArea()

      VStack(spacing: 16) {
        if let scopedTask {
          HistoryTaskScopeHeaderView(
            taskTitle: scopedTask.title,
            completionCountText: String(localized: .historyTaskScopeCount(Int32(scopedCompletions.count))),
            clearAction: clearTaskScope
          )
          .padding(.horizontal)
          .padding(.top)
        }

        switch presentationState {
        case .noTasks:
          emptyStateView
        case .noCompletions:
          noCompletionsStateView
        case .taskNoCompletions:
          taskNoCompletionsStateView
        case .searchEmpty:
          searchEmptyStateView
        case .content:
          ScrollView {
            LazyVStack(spacing: 12) {
              ForEach(filteredCompletions) { completion in
                CompletionHistoryRow(completion: completion, fallbackCutoff: fallbackCutoff)
              }
            }
            .padding(.horizontal)
            .padding(.bottom)
          }
        }
      }
    }
    .navigationChromeTitle(
      semanticTitle: String(localized: .historyTitle),
      visualTitle: Text(.historyTitle),
      usesEditorToolbarRole: false
    )
    .searchable(text: $searchText, prompt: String(localized: .historySearchPlaceholder))
    .accessibilityIdentifier("history.view")
  }

  private func clearTaskScope() {
    navigationRouter.selectedHistoryTaskId = nil
  }

  private var searchEmptyStateView: some View {
    ContentUnavailableView {
      Label {
        Text(.tasksNoTasksFound)
      } icon: {
        Image(systemName: "magnifyingglass")
      }
    } description: {
      Text(.tasksNoTasksFilterDescription)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("history.state.searchEmpty")
  }

  private var emptyStateView: some View {
    ContentUnavailableView {
      Label {
        Text(.historyEmptyNoTasks)
      } icon: {
        Image(systemName: "clock.arrow.circlepath")
      }
    } description: {
      Text(.historyEmptyNoTasksDescription)
    } actions: {
      Button {
        navigationRouter.selectedTab = .tasks
        navigationRouter.shouldTriggerAddTask = true
      } label: {
        Text(.historyEmptyCreateFirstTask)
          .font(.headline)
      }
      .buttonStyle(.borderedProminent)
      .accessibilityIdentifier("history.createFirstTaskButton")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("history.state.noTasks")
  }

  private var noCompletionsStateView: some View {
    ContentUnavailableView {
      Label {
        Text(.historyEmptyNoStats)
      } icon: {
        Image(systemName: "clock.badge.questionmark")
      }
    } description: {
      Text(.historyEmptyNoStatsDescription)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("history.state.noCompletions")
  }

  private var taskNoCompletionsStateView: some View {
    ContentUnavailableView {
      Label {
        Text(.historyTaskEmptyTitle)
      } icon: {
        Image(systemName: "clock.badge.questionmark")
      }
    } description: {
      Text(.historyTaskEmptyDescription)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("history.state.taskNoCompletions")
  }
}

struct CompletionHistoryRow: View {
  let completion: CareTaskCompletion
  var fallbackCutoff: Date?

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: completion.task?.displayIconName ?? CareTaskCategory.general.iconName)
        .foregroundColor(statusColor)
        .font(.title3)
        .frame(width: 32)

      VStack(alignment: .leading, spacing: 4) {
        Text(completion.task?.title ?? String(localized: .taskUnknownTask))
          .font(.subheadline)
          .fontWeight(.medium)
          .foregroundStyle(.primary)

        HStack(spacing: 4) {
          let timestamp = HistoryPresentation.rowTimestamp(for: completion)
          Text(timestamp.day, format: CompletionTimestamp.dateStyle)
            .font(.caption)
            .foregroundStyle(.secondary)

          // A day filled in late has no real time of day, so it shows the day alone.
          if let time = timestamp.time {
            Text(verbatim: "•")
              .font(.caption)
              .foregroundStyle(.tertiary)

            Text(time, format: CompletionTimestamp.timeStyle)
              .font(.caption)
              .foregroundStyle(.secondary)
          }

          let displayCats = HistoryPresentation.displayCats(for: completion, fallbackCutoff: fallbackCutoff)
          if displayCats.isEmpty == false {
            Text(verbatim: "•")
              .font(.caption)
              .foregroundStyle(.tertiary)

            Text(displayCats.map(\.name).joined(separator: ", "))
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }

      Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(Color(UIColor.secondarySystemGroupedBackground))
    .cornerRadius(12)
    .accessibilityIdentifier("history.row.\(completion.task?.title ?? "unknown")")
  }

  private var statusColor: Color {
    completion.wasOnTime ? .green : .orange
  }
}

#if DEBUG
#Preview {
  PreviewHost(scenario: .history) {
    NavigationStack {
      HistoryView(selectedTab: .constant(.tasks))
    }
  }
}
#endif
