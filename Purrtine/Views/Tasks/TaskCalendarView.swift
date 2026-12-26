import SwiftUI

/// The Tasks screen's calendar mode: the system month grid on top, the selected day's tasks under it.
/// One `List` holds both, so the day's rows get the same swipe actions, and the same delete
/// confirmation, as list mode.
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
        // The day panel keeps the selected day while the person browses another month.
        let days = monthDays.contains(selectedDay) ? monthDays : monthDays + [selectedDay]
        let tasksByDate = TaskCalendarDerivation.tasksByDate(from: tasks, in: days, calendar: calendar)
        let monthDots = TaskCalendarDerivation.dotStates(for: monthDays, in: tasksByDate, calendar: calendar)
        let dayTasks = TaskCalendarDerivation.dayPanelTasks(on: selectedDay, in: tasksByDate, calendar: calendar)

        List {
            TaskMonthCalendar(
                selectedDate: $selectedDate,
                visibleMonth: $visibleMonth,
                calendar: calendar,
                dots: monthDots,
                todayRevision: todayRevision
            )
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            Section {
                if tasks.isEmpty {
                    noTasksView
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if dayTasks.isEmpty {
                    noTasksOnDayView
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(dayTasks) { task in
                        taskRow(task, calendar: calendar)
                    }
                }
            } header: {
                dayHeader(taskCount: dayTasks.count, calendar: calendar)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .addingFloatingTabBarScrollClearance()
    }

    /// Today sits in the day header, which stays pinned while the day's tasks scroll: the month grid already
    /// fills most of a phone screen, and a row of its own would push the day further down.
    private func todayButton(calendar: Calendar) -> some View {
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

    private func dayHeader(taskCount: Int, calendar: Calendar) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedDate.formatted(Date.FormatStyle(
                    date: .complete, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone
                )))
                .font(.headline)
                .foregroundStyle(.primary)

                Group {
                    if taskCount > 0 {
                        Text(String(localized: .taskCalendarDayTaskCount(Int32(taskCount))))
                    } else {
                        Text(.taskCalendarNoTasks)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            todayButton(calendar: calendar)
        }
        .textCase(nil)
    }

    /// The same row and swipe actions as list mode. Delete asks first, through the screen's alert.
    private func taskRow(_ task: CareTask, calendar: Calendar) -> some View {
        TaskRow(
            task: task,
            completionRefusal: viewModel.calendarCompletionRefusal(of: task, on: selectedDate)
        ) {
            viewModel.presentTaskEdit(task)
        } onComplete: {
            handleTaskCompletion(task, calendar: calendar)
        } onDelete: {
            viewModel.requestTaskDeletion(task)
        }
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .listRowBackground(Color.clear)
    }

    private var noTasksView: some View {
        ContentUnavailableView {
            Label {
                Text(.tasksNoTasksFound)
            } icon: {
                WhiskersCatView()
            }
        } description: {
            Text(.tasksNoTasksFilterDescription)
        }
        // Without this the taller cat makes the list row cut the title off at the largest text sizes.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("taskCalendar.noTasks")
    }

    private var noTasksOnDayView: some View {
        ContentUnavailableView {
            Label {
                Text(.taskCalendarNoTasksDate)
            } icon: {
                WhiskersCatView()
            }
        }
        // Without this the taller cat makes the list row cut the title off at the largest text sizes.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("taskCalendar.noTasksOnDay")
    }

    private func handleTaskCompletion(_ task: CareTask, calendar: Calendar) {
        guard !TaskCalendarDerivation.hasCompletion(for: task, on: selectedDate, calendar: calendar) else { return }

        // The row offers Complete only on a day the rules accept. A refusal here is a race (the state
        // changed since the row was drawn); the view model shows it before any sheet opens.
        viewModel.handleCalendarCompletion(of: task, on: selectedDate)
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
