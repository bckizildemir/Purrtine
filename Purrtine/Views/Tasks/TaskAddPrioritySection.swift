import SwiftUI

/// The priority row of the add-task and edit-task forms. The menu's choices are a `Picker`, so the system
/// draws the checkmark and the selected state; the row keeps the form's look.
struct TaskAddPrioritySection: View {
    @Binding var selectedPriority: CareTaskPriority

    var body: some View {
        Menu {
            Picker(String(localized: .tasksConfigPriority), selection: $selectedPriority) {
                ForEach(CareTaskPriority.allCases, id: \.self) { priority in
                    Text(priority.displayName)
                        .tag(priority)
                }
            }
            .pickerStyle(.inline)
        } label: {
            SimpleOptionRow(
                icon: "exclamationmark",
                iconColor: Theme.iconPriority,
                title: String(localized: .tasksConfigPriority),
                value: selectedPriority.displayName
            )
        }
        .accessibilityIdentifier("taskForm.priorityMenu")
    }
}

#Preview {
    @Previewable @State var selectedPriority: CareTaskPriority = .high

    TaskAddPrioritySection(selectedPriority: $selectedPriority)
}
