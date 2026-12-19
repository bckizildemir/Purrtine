import SwiftUI

struct TaskCalendarView: View {
    @Environment(\.calendar) private var environmentCalendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    @State private var visibleMonth: Date?
    @State private var todayRevision = 0

    @Binding var selectedDate: Date
    let tasks: [CareTask]
    let viewModel: TaskManagementViewModel

    init(tasks: [CareTask], selectedDate: Binding<Date>, viewModel: TaskManagementViewModel) {
        self.tasks = tasks
        self._selectedDate = selectedDate
        self.viewModel = viewModel
    }

    private var calendar: Calendar {
        var calendar = environmentCalendar
        calendar.locale = locale
        calendar.timeZone = timeZone
        return calendar
    }

    var body: some View {
        let calendar = calendar
        let monthDays = TaskCalendarDerivation.daysInMonth(containing: visibleMonth ?? selectedDate, calendar: calendar)
        let selectedDay = calendar.startOfDay(for: selectedDate)
        // Keep the day panel meaningful while the user browses a month without selecting another day.
        let days = monthDays.contains(selectedDay) ? monthDays : monthDays + [selectedDay]
        let tasksByDate = TaskCalendarDerivation.tasksByDate(from: tasks, in: days, calendar: calendar)
        let monthDots = TaskCalendarDerivation.dotStates(for: monthDays, in: tasksByDate, calendar: calendar)

        return VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    let today = calendar.startOfDay(for: Date())
                    selectedDate = today
                    visibleMonth = today
                    todayRevision += 1
                } label: {
                    Text(.generalToday)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .accessibilityIdentifier("taskCalendar.todayButton")
            }
            .padding(.horizontal)

            TaskMonthCalendar(
                selectedDate: $selectedDate,
                visibleMonth: $visibleMonth,
                calendar: calendar,
                dots: monthDots,
                todayRevision: todayRevision
            )
            .padding(.horizontal, 12)

            Spacer(minLength: 0)
            Divider()
                .background(Color(.systemFill))
                .padding(.horizontal, 12)

            if tasks.isEmpty {
                emptyStateView
            } else {
                selectedDateTasks(tasksByDate: tasksByDate)
            }
        }
    }

    // MARK: - Empty State View
    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 24) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 64))
                .foregroundColor(.gray.opacity(0.6))

            VStack(spacing: 8) {
                Text(.tasksNoTasksFound)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.primary)

                Text(.tasksNoTasksFilterDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .padding(.bottom, floatingTabBarClearance)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16, corners: [.topLeft, .topRight])
    }

    // MARK: - Selected Date Tasks
    @ViewBuilder
    private func selectedDateTasks(tasksByDate: [Date: [CareTask]]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedDate.formatted(Date.FormatStyle(
                        date: .complete, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone
                    )))
                        .font(.headline)
                        .foregroundStyle(.primary)

                    if let tasksForDay = tasksByDate[calendar.startOfDay(for: selectedDate)] {
                        Text(String(localized: .taskCalendarDayTaskCount(Int32(tasksForDay.count))))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(.taskCalendarNoTasks)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top)

            if let tasksForDay = tasksByDate[calendar.startOfDay(for: selectedDate)], !tasksForDay.isEmpty {
                selectedDateTasksList(for: tasksForDay)
                    .padding(.horizontal)
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)

                    Text(.taskCalendarNoTasksDate)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            }
        }
        .padding(.bottom, floatingTabBarClearance)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16, corners: [.topLeft, .topRight])
    }

    /// Keeps the last row reachable above the iOS 26 floating tab bar while
    /// letting the panel background itself extend to the screen edge.
    private var floatingTabBarClearance: CGFloat {
        if #available(iOS 26.0, *) {
            return 128
        }
        return 0
    }

    @ViewBuilder
    private func selectedDateTasksList(for tasksForDay: [CareTask]) -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 8) {
                selectedDateTasksStack(for: tasksForDay)
            }
        } else {
            selectedDateTasksStack(for: tasksForDay)
        }
    }

    private func selectedDateTasksStack(for tasksForDay: [CareTask]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(tasksForDay.sorted { ($0.nextDueDate ?? Date()) < ($1.nextDueDate ?? Date()) }) { task in
                TaskRow(
                    task: task,
                    completionRefusal: viewModel.calendarCompletionRefusal(of: task, on: selectedDate)
                ) {
                    viewModel.presentTaskEdit(task)
                } onComplete: {
                    handleTaskCompletion(task)
                } onDelete: {
                    viewModel.requestTaskDeletion(task)
                }
                // Rows sit in a ScrollView here, where List's swipe actions are not always available.
                .contextMenu {
                    Button(role: .destructive) {
                        viewModel.requestTaskDeletion(task)
                    } label: {
                        Label(String(localized: .tasksRowDelete), systemImage: "trash")
                    }
                }
                .accessibilityAction(named: Text(.tasksRowDelete)) {
                    viewModel.requestTaskDeletion(task)
                }
                .padding(.horizontal, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Helper Methods
    private func handleTaskCompletion(_ task: CareTask) {
        guard !TaskCalendarDerivation.hasCompletion(for: task, on: selectedDate, calendar: calendar) else { return }

        // The row offers Complete only on a day the rules accept. A refusal here is a race (the state
        // changed since the row was drawn); the view model shows it before any sheet opens.
        viewModel.handleCalendarCompletion(of: task, on: selectedDate)
    }

}

// MARK: - Corner Radius Extension
extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

nonisolated struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

#if DEBUG
#Preview {
    PreviewHost(scenario: .standard) {
        TaskCalendarView(
            tasks: PreviewData.firstTask().map { [$0] } ?? [],
            selectedDate: .constant(Date()),
            viewModel: TaskManagementViewModel()
        )
    }
}
#endif
