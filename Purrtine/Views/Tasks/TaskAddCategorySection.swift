import SwiftUI

/// The category row of the add-task and edit-task forms. The menu's choices are a `Picker`, so the system
/// draws the checkmark and the selected state; the row keeps the form's look.
struct TaskAddCategorySection: View {
    let selectedCategory: CareTaskCategory
    let iconColor: Color
    let onSelect: (CareTaskCategory) -> Void

    var body: some View {
        Menu {
            Picker(String(localized: .tasksConfigCategory), selection: selection) {
                ForEach(CareTaskCategory.allCases, id: \.self) { category in
                    Label(category.displayName, systemImage: category.iconName)
                        .tag(category)
                }
            }
            .pickerStyle(.inline)
        } label: {
            SimpleOptionRow(
                icon: selectedCategory.iconName,
                iconColor: iconColor,
                title: String(localized: .tasksConfigCategory),
                value: selectedCategory.displayName
            )
        }
        .accessibilityIdentifier("taskForm.categoryMenu")
    }

    /// A pick goes to the form through `onSelect`, because the form also moves the task's icon to the new
    /// category. An `onChange` there would also fire when the edit form loads a task, and would replace a
    /// task's own icon with its category's.
    private var selection: Binding<CareTaskCategory> {
        Binding {
            selectedCategory
        } set: { category in
            onSelect(category)
        }
    }
}

#Preview {
    @Previewable @State var selectedCategory: CareTaskCategory = .feeding

    TaskAddCategorySection(
        selectedCategory: selectedCategory,
        iconColor: .orange
    ) { category in
        selectedCategory = category
    }
}
