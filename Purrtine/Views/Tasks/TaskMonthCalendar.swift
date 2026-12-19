import SwiftUI
import UIKit

/// UIKit owns the month navigation; SwiftUI owns the selected day and visible-month decorations.
struct TaskMonthCalendar: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var selectedDate: Date
    @Binding var visibleMonth: Date?
    let calendar: Calendar
    let dots: [Date: [TaskCalendarDerivation.DotState]]
    let todayRevision: Int

    init(
        selectedDate: Binding<Date>,
        visibleMonth: Binding<Date?>,
        calendar: Calendar,
        dots: [Date: [TaskCalendarDerivation.DotState]],
        todayRevision: Int
    ) {
        self._selectedDate = selectedDate
        self._visibleMonth = visibleMonth
        self.calendar = calendar
        self.dots = dots
        self.todayRevision = todayRevision
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        view.tintColor = UIColor(Theme.accent)
        view.accessibilityIdentifier = "taskCalendar.monthGrid"
        view.delegate = context.coordinator
        view.selectionBehavior = UICalendarSelectionSingleDate(delegate: context.coordinator)
        view.setContentHuggingPriority(.required, for: .vertical)
        context.coordinator.synchronize(self, with: view, initial: true)
        return view
    }

    func updateUIView(_ view: UICalendarView, context: Context) {
        context.coordinator.synchronize(self, with: view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICalendarView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = uiView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        return fit.height > 0 ? CGSize(width: width, height: fit.height) : nil
    }

    @MainActor
    final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        private var parent: TaskMonthCalendar
        private var displayedDots: [Date: [TaskCalendarDerivation.DotState]] = [:]
        private var isSynchronizing = false

        init(parent: TaskMonthCalendar) {
            self.parent = parent
        }

        func synchronize(_ updated: TaskMonthCalendar, with view: UICalendarView, initial: Bool = false) {
            let old = parent
            let didChangeCalendar = initial || old.calendar != updated.calendar
            let didJumpToToday = old.todayRevision != updated.todayRevision
            parent = updated
            isSynchronizing = true
            defer { isSynchronizing = false }

            let anchor = updated.visibleMonth ?? updated.selectedDate
            if didChangeCalendar {
                view.calendar = updated.calendar
                if let locale = updated.calendar.locale { view.locale = locale }
                view.timeZone = updated.calendar.timeZone
            }
            if didChangeCalendar || didJumpToToday {
                view.setVisibleDateComponents(
                    components(for: anchor), animated: !didChangeCalendar && !updated.reduceMotion
                )
            }

            let selectedDay = updated.calendar.startOfDay(for: updated.selectedDate)
            if let selection = view.selectionBehavior as? UICalendarSelectionSingleDate {
                let current = selection.selectedDate.flatMap { updated.calendar.date(from: $0) }
                if current != selectedDay {
                    selection.setSelected(components(for: selectedDay), animated: !initial && !updated.reduceMotion)
                }
            }

            let previous = displayedDots
            displayedDots = updated.dots
            let changedDays = TaskCalendarDerivation.changedDecorationDays(from: previous, to: displayedDots)
            if !changedDays.isEmpty {
                view.reloadDecorations(forDateComponents: changedDays.map { components(for: $0) }, animated: false)
            }
        }

        func calendarView(
            _ calendarView: UICalendarView,
            didChangeVisibleDateComponentsFrom previousDateComponents: DateComponents
        ) {
            guard !isSynchronizing,
                  let date = parent.calendar.date(from: calendarView.visibleDateComponents),
                  let month = parent.calendar.dateInterval(of: .month, for: date)?.start else { return }
            if parent.visibleMonth != month { parent.visibleMonth = month }
        }

        func dateSelection(
            _ selection: UICalendarSelectionSingleDate,
            canSelectDate dateComponents: DateComponents?
        ) -> Bool {
            dateComponents != nil
        }

        func dateSelection(
            _ selection: UICalendarSelectionSingleDate,
            didSelectDate dateComponents: DateComponents?
        ) {
            guard !isSynchronizing, let dateComponents,
                  let date = parent.calendar.date(from: dateComponents) else { return }
            parent.selectedDate = parent.calendar.startOfDay(for: date)
        }

        func calendarView(
            _ calendarView: UICalendarView, decorationFor dateComponents: DateComponents
        ) -> UICalendarView.Decoration? {
            guard let date = parent.calendar.date(from: dateComponents),
                  let dots = displayedDots[parent.calendar.startOfDay(for: date)], !dots.isEmpty else { return nil }
            return .customView { DayDotsView(dots: dots) }
        }

        private func components(for date: Date) -> DateComponents {
            var components = parent.calendar.dateComponents([.era, .year, .month, .day], from: date)
            components.calendar = parent.calendar
            return components
        }
    }
}

// UICalendarView gives a decoration its supplied frame, rather than laying out constraints.
private final class DayDotsView: UIView {
    private static let diameter: CGFloat = 6
    private static let gap: CGFloat = 2

    private let dots: [TaskCalendarDerivation.DotState]

    init(dots: [TaskCalendarDerivation.DotState]) {
        self.dots = dots
        let width = CGFloat(dots.count) * Self.diameter + CGFloat(dots.count - 1) * Self.gap
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: Self.diameter))
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) {
            (view: Self, _) in view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ rect: CGRect) {
        for (index, dot) in dots.enumerated() {
            let x = CGFloat(index) * (Self.diameter + Self.gap)
            let frame = CGRect(x: x, y: 0, width: Self.diameter, height: Self.diameter)
            let color = UIColor(dot.category.tint).resolvedColor(with: traitCollection)
            if dot.isCompleted {
                color.setStroke()
                let ring = UIBezierPath(ovalIn: frame.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                ring.stroke()
            } else {
                color.setFill()
                UIBezierPath(ovalIn: frame).fill()
            }
        }
    }
}
