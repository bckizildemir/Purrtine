import Foundation
import NaturalLanguage

struct TaskAssistantInterpreter {
    enum Interpretation {
        case confirmation(TaskAssistantConfirmation)
        case clarification(TaskAssistantClarification)
        case taskDisambiguation(TaskAssistantTaskDisambiguation)
        case intentSelection(TaskAssistantIntentSelection)
        case assistantMessage(String)
    }

    private enum Command {
        case complete
        case postpone(minutes: Int)
        case open

        var kind: TaskAssistantCommandKind {
            switch self {
            case .complete: return .complete
            case .postpone: return .postpone
            case .open: return .open
            }
        }
    }

    private enum TurkishPeriodTime {
        case exact(TimeOfDay)
        case nonExact
    }

    private struct QueryAnalysis {
        let normalizedText: String
        let dominantLanguage: NLLanguage
        let significantTokens: [String]
        let expandedTokens: Set<String>
        let phrases: Set<String>
        /// A clock time stated in the text ("at 9", "9:30 pm", "saat 21.30'da"), read from the raw text
        /// because normalizing drops the ":" and ".". Used only together with a named day.
        let completionTime: TimeOfDay?
    }

    private struct RankedTask {
        let task: CareTask
        let score: Int
        let explicitMatchScore: Int
        let selectedCats: [Cat]
    }

    func interpret(
        text: String,
        tasks: [CareTask],
        referenceDate: Date = Date()
    ) -> Interpretation {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        var result = read(text: text, tasks: tasks, referenceDate: referenceDate)
        // A message about care never ends without something to tap.
        if case .assistantMessage(let message) = result, message == String(localized: .taskAssistantNoMatch),
           TaskAssistantCareReport.isWithinLimits(typed),
           var list = choiceList(typed: typed, tasks: tasks, referenceDate: referenceDate) {
            list.replacesNoMatch = true
            result = .taskDisambiguation(list)
        }
        let isDayUnread = isDayUnread(typed: typed, tasks: tasks, referenceDate: referenceDate)
        let asksWhichCat = isCatUnclear(typed: typed, tasks: tasks)
        switch result {
        case .taskDisambiguation(var list):
            // Only a clear done report goes from a tap to the confirm card.
            let wording = TaskAssistantPlainWording.apply(to: typed, catNames: catNames)
            let isReport = reportsCare(wording, catNames: catNames) && asks(typed, catNames: catNames) == false
            list.confirmsOnTap = isReport
                && detectExplicitCommand(in: analyze(wording), isReport: isReport) == nil
                && TaskAssistantCareReport(words: tokenize(wording)).isNotDone == false
                && tokenize(typed).contains { $0.hasPrefix("forgot") || $0.hasPrefix("unut") } == false
                && typed.contains("?") == false
            list.isDayUnread = isDayUnread
            list.asksWhichCat = asksWhichCat
            result = .taskDisambiguation(list)
        case .intentSelection(var selection):
            selection.isDayUnread = isDayUnread
            selection.asksWhichCat = asksWhichCat
            result = .intentSelection(selection)
        case .confirmation, .clarification, .assistantMessage:
            break
        }
        return namingToday(result, typed: typed, referenceDate: referenceDate)
    }

    private func asks(_ typed: String, catNames: [String]) -> Bool {
        isQuestion(String(TaskAssistantCareReport.withoutNote(typed)), catNames: catNames)
    }

    private func isDayUnread(typed: String, tasks: [CareTask], referenceDate: Date) -> Bool {
        let known = tasks.flatMap { $0.assignedCats.map(\.name) + [$0.title] }
        if TaskAssistantCareReport.leavesDayUnread(typed, known: known) { return true }
        // "At 9" with no day, said before 9, is not today's 9.
        let body = String(TaskAssistantCareReport.withoutNote(typed))
        guard detectCompletionDate(in: analyze(body), referenceDate: referenceDate) == nil,
              let time = detectCompletionTime(in: body)?.date(on: referenceDate) else {
            return false
        }
        return time > referenceDate
    }

    private func isCatUnclear(typed: String, tasks: [CareTask]) -> Bool {
        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        let body = String(TaskAssistantCareReport.withoutNote(typed))
        if TaskAssistantCareReport.namesCatsApart(body, catNames: catNames) { return true }
        return tasks.contains { $0.assignedCats.count > 1 }
            && mentionedCatIDs(in: typed, tasks: tasks).isEmpty
            && TaskAssistantCareReport.speaksOfOneUnnamedCat(body)
    }

    /// "At 9" or "an hour ago" is today. A card for a task whose open day is another one has to
    /// name today, or Confirm would record that other day.
    private func namingToday(_ result: Interpretation, typed: String, referenceDate: Date) -> Interpretation {
        let body = String(TaskAssistantCareReport.withoutNote(typed))
        guard detectCompletionTime(in: body) != nil || TaskAssistantCareReport.saysTimeOfDay(body),
              detectCompletionDate(in: analyze(body), referenceDate: referenceDate) == nil else {
            return result
        }
        let isOpenElsewhen = { (task: CareTask) in
            TaskActionService.openOccurrence(of: task).map {
                Calendar.current.isDate($0, inSameDayAs: referenceDate) == false
            } == true
        }
        let actionNamingToday = { (action: TaskAssistantAction) -> TaskAssistantAction? in
            guard case .complete(let task, nil, let time, let notes, let cats) = action,
                  isOpenElsewhen(task) else { return nil }
            return .complete(
                task: task,
                completedForDate: referenceDate,
                completedAtTime: time,
                notes: notes,
                cats: cats
            )
        }
        switch result {
        case .confirmation(let card):
            guard let action = actionNamingToday(card.action) else { return result }
            return .confirmation(
                TaskAssistantConfirmation(title: card.title, message: confirmationMessage(for: action), action: action)
            )
        case .taskDisambiguation(var list):
            if list.completedForDate == nil, list.choices.contains(where: { isOpenElsewhen($0.task) }) {
                list.completedForDate = referenceDate
            }
            return .taskDisambiguation(list)
        case .intentSelection(let selection):
            guard selection.completedForDate == nil, isOpenElsewhen(selection.task) else { return result }
            return .intentSelection(
                TaskAssistantIntentSelection(
                    task: selection.task,
                    selectedCats: selection.selectedCats,
                    completedForDate: referenceDate,
                    completedAtTime: selection.completedAtTime,
                    notes: selection.notes,
                    isDayUnread: selection.isDayUnread,
                    asksWhichCat: selection.asksWhichCat
                )
            )
        case .clarification(let question):
            return .clarification(
                TaskAssistantClarification(
                    message: question.message,
                    suggestions: question.suggestions.map { suggestion in
                        TaskAssistantSuggestion(
                            title: suggestion.title,
                            subtitle: suggestion.subtitle,
                            action: actionNamingToday(suggestion.action) ?? suggestion.action
                        )
                    }
                )
            )
        case .assistantMessage:
            return result
        }
    }

    /// The open tasks that fit the care, else the named cat, else today's open ones. Nil for a
    /// message that names no care and no cat, or with nothing open.
    private func choiceList(
        typed: String,
        tasks: [CareTask],
        referenceDate: Date
    ) -> TaskAssistantTaskDisambiguation? {
        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        let wording = TaskAssistantPlainWording.apply(to: typed, catNames: catNames)
        let analysis = analyze(wording)
        let cats = mentionedCatIDs(in: typed, tasks: tasks)
        let table = careTable(for: wording, tasks: tasks)
        let report = TaskAssistantCareReport(words: tokenize(wording))
        guard cats.isEmpty == false || table.namesACare || report.pastVerbStems.isEmpty == false
                || tasks.contains(where: { names($0, in: analysis) }) else {
            return nil
        }

        let today = Calendar.current.startOfDay(for: referenceDate)
        let open = tasks.filter { task in
            TaskActionService.openOccurrence(of: task) != nil
                && task.isCompletedToday(referenceDate: referenceDate) == false
                && (cats.isEmpty || task.assignedCats.contains { cats.contains($0.id) })
        }
        var listed = open.filter { names($0, in: analysis) || table.allows($0) }
        if listed.isEmpty, cats.isEmpty == false { listed = open }
        if listed.isEmpty {
            listed = open.filter { TaskActionService.openOccurrence(of: $0).map { $0 <= today } == true }
        }
        guard listed.isEmpty == false else { return nil }

        // Cats named apart are not sure to be the ones cared for: the card then names all.
        let isApart = TaskAssistantCareReport.namesCatsApart(typed, catNames: catNames)
        let timeBack = TaskAssistantCareReport.timeBack(in: wording)
        var day = namesTwoDifferentDays(wording)
            ? nil
            : detectCompletionDate(in: analysis, referenceDate: referenceDate)
        if case .seconds(let seconds) = timeBack, timeBack.reachesBeforeToday(of: referenceDate) {
            day = referenceDate.addingTimeInterval(-seconds)
        }
        return TaskAssistantTaskDisambiguation(
            message: String(localized: .taskAssistantTaskDisambiguation),
            choices: listed.prefix(6).map { task in
                TaskAssistantTaskChoice(
                    task: task,
                    selectedCats: isApart ? [] : task.assignedCats.filter { cats.contains($0.id) }
                )
            },
            completedForDate: day,
            completedAtTime: nil,
            notes: notes(in: typed)
        )
    }

    private func isUnsure(clause: String, typed: String, catNames: [String], referenceDate: Date) -> Bool {
        let note = TaskAssistantCareReport.note(of: typed)
        let noteTakesBack = note.map { note in
            TaskAssistantCareReport.namesDayOrDenial(tokenize(note)) || detectCompletionTime(in: note) != nil
                || TaskAssistantCareReport.timeBack(in: note) != .unsaid
        } == true
        return noteTakesBack
            || TaskAssistantCareReport.timeBack(in: typed).reachesBeforeToday(of: referenceDate)
            || isQuestion(TaskAssistantCareReport.withoutOpeners(clause), catNames: catNames)
    }

    private func read(
        text: String,
        tasks: [CareTask],
        referenceDate: Date
    ) -> Interpretation {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return .assistantMessage(String(localized: .taskAssistantEmptyInput))
        }

        guard TaskAssistantCareReport.isWithinLimits(trimmedText) else {
            return .assistantMessage(String(localized: .taskAssistantNoMatch))
        }

        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        let wording = TaskAssistantPlainWording.apply(to: trimmedText, catNames: catNames)
        let analysis = analyze(wording)
        let isReport = reportsCare(wording, catNames: catNames) && asks(trimmedText, catNames: catNames) == false
        // A note after a report ("Note: remind me …") is not an order.
        let explicitCommand = detectExplicitCommand(
            in: isReport ? analyze(TaskAssistantCareReport.parts(of: wording).joined(separator: " ")) : analysis,
            isReport: isReport
        )
        // A report names its task, day and time only in the parts that say the care was done, so
        // another part ("… still have to give the medicine", "Yesterday was noisy") never picks them.
        var taskAnalysis = analysis
        var isNarrowed = false
        // The typed text that day, cat and care are read from.
        var source = trimmedText
        var report = wording
        if explicitCommand == nil, isReport {
            guard let clause = TaskAssistantCareReport.soleClause(of: trimmedText, catNames: catNames) else {
                // No choices: a button would carry a cat or a day from a message that was not understood.
                return namesTwoDifferentDays(wording)
                    ? .assistantMessage(String(localized: .taskAssistantWhichDay))
                    : .assistantMessage(String(localized: .taskAssistantNoMatch))
            }
            guard isUnsure(clause: clause, typed: trimmedText, catNames: catNames, referenceDate: referenceDate) == false,
                  isDayUnread(typed: trimmedText, tasks: tasks, referenceDate: referenceDate) == false,
                  isCatUnclear(typed: trimmedText, tasks: tasks) == false else {
                return .assistantMessage(String(localized: .taskAssistantNoMatch))
            }
            source = clause
            report = TaskAssistantPlainWording.apply(to: clause, catNames: catNames)
            isNarrowed = tokenize(report) != tokenize(wording)
            taskAnalysis = analyze(report)
        }
        let namesTwoDays = explicitCommand == nil && isReport && namesTwoDifferentDays(report)
        let named = mentionedCatIDs(in: source, tasks: tasks)
        let table = explicitCommand == nil && isReport && isClearOrder(report) == false
            ? careTable(for: report, tasks: tasks)
            : nil
        let mayRecord = { (task: CareTask) in
            // A question about two cats may still list each one's task.
            (isReport == false || named.isSubset(of: task.assignedCats.map(\.id))) && table?.allows(task) != false
        }
        let completedForDate = namesTwoDays ? nil : detectCompletionDate(in: taskAnalysis, referenceDate: referenceDate)
        // A time of day belongs to a named day: "yesterday at 9" is a completion time, "at 9" alone is not.
        let completedAtTime = completedForDate == nil ? nil : taskAnalysis.completionTime
        let extractedNotes = notes(in: trimmedText)

        // No open/postpone keyword, and no report of care with a verb for a candidate task's
        // category — the command itself is
        // ambiguous, not just the task. Ask which task, then what to do with it, rather than
        // silently assuming `.complete`.
        // Only a report of care that already happened may offer to record it. A question, request,
        // need or wish is asked back ("what do you want to do?").
        guard explicitCommand != nil
                || (isReport && hasCompletionVerbEvidence(in: taskAnalysis, tasks: tasks)) else {
            return interpretWithoutCommand(
                analysis: taskAnalysis,
                typed: source,
                isNarrowed: isNarrowed,
                tasks: tasks,
                referenceDate: referenceDate,
                completedForDate: completedForDate,
                completedAtTime: completedAtTime,
                notes: extractedNotes,
                mayRecord: mayRecord,
                listsTasks: table?.namesACareVerb == true
            )
        }

        let command = explicitCommand ?? .complete
        var candidates = rankedTasks(
            for: taskAnalysis,
            typed: source,
            tasks: tasks,
            command: command,
            referenceDate: referenceDate
        )
        // Two things named ("fed Luna but forgot the medicine"): which was done is not clear.
        if explicitCommand == nil {
            let named = candidates.filter { names($0.task, in: taskAnalysis) }
            if Set(named.map(\.task.category)).count > 1 {
                return askWhichTask(named, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: extractedNotes)
            }
        }
        // A done card only for a sentence understood to the last word, naming one day.
        if explicitCommand == nil {
            if namesTwoDays {
                return .assistantMessage(String(localized: .taskAssistantWhichDay))
            }
            if isUnderstood(report, tasks: tasks) == false {
                return interpretWithoutCommand(
                    analysis: taskAnalysis,
                    typed: source,
                    isNarrowed: true,
                    tasks: tasks,
                    referenceDate: referenceDate,
                    completedForDate: completedForDate,
                    completedAtTime: completedAtTime,
                    notes: extractedNotes,
                    mayRecord: mayRecord,
                    listsTasks: table?.namesACareVerb == true
                )
            }
        }
        let allowed = candidates.filter { mayRecord($0.task) }
        if allowed.isEmpty, candidates.isEmpty == false {
            // One button for another care would be a card by another name.
            return (table?.namesACareVerb == true ? candidates.count : candidates.filter({ isEligibleMatch($0, for: command) }).count) > 1
                ? askWhichTask(candidates, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: extractedNotes)
                : .assistantMessage(String(localized: .taskAssistantNoMatch))
        }
        let ranked = candidates
        candidates = allowed
        // In a narrowed report the thing it names beats the verb ("changed the water" is not the
        // litter). Naming nothing, the verb must fit exactly one task.
        var isOnlyNamedTask = false
        if isNarrowed, case .complete = command {
            let named = candidates.filter { names($0.task, in: taskAnalysis) }
            if named.isEmpty == false {
                candidates = named
                isOnlyNamedTask = named.count == 1
            } else if candidates.filter({ hasVerb(for: $0.task.category, in: taskAnalysis) }).count > 1 {
                return askWhichTask(candidates, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: extractedNotes)
            }
        }
        // "I fed the cats": with one open task of that kind, there is nothing to choose.
        if case .complete = command, speaksOfTheCats(taskAnalysis) {
            let open = candidates.filter {
                names($0.task, in: taskAnalysis) && $0.task.isCompletedToday(referenceDate: referenceDate) == false
            }
            if open.count == 1 {
                candidates = open
                isOnlyNamedTask = true
            }
        }
        // When the reporting part alone is too thin to name a task, ask which one.
        let unmatched = { () -> Interpretation in
            // A report that fits no card still gets the tasks to pick from, the fitting one first.
            if table?.namesACareVerb == true, ranked.count > 1 {
                let others = ranked.filter { other in candidates.contains { $0.task.id == other.task.id } == false }
                return askWhichTask(candidates + others, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: extractedNotes)
            }
            guard isNarrowed, candidates.isEmpty == false else {
                return .assistantMessage(String(localized: .taskAssistantNoMatch))
            }
            return askWhichTask(candidates, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: extractedNotes)
        }

        guard let bestCandidate = candidates.first,
              isOnlyNamedTask || isEligibleMatch(bestCandidate, for: command) else {
            return unmatched()
        }

        let relevantCandidates = candidates.filter { candidate in
            candidate.explicitMatchScore >= minimumClarificationExplicitScore(for: command)
                && candidate.score >= minimumClarificationScore(for: command)
        }
        var topCandidates = Array(relevantCandidates.prefix(3))

        if shouldClarify(topCandidates, bestCandidate: bestCandidate, for: command) {
            // A tie on a complete request ignores tasks already completed today (Home's rule): none
            // left says so, one left is confirmed directly when it is a confident match, otherwise
            // the card or clarification lists the open ones. The filter runs before the top-3 cut.
            if case .complete = command {
                let openCandidates = relevantCandidates.filter { candidate in
                    candidate.task.isCompletedToday(referenceDate: referenceDate) == false
                }
                if openCandidates.isEmpty {
                    return .assistantMessage(String(localized: .taskAssistantAlreadyDoneToday))
                }
                topCandidates = Array(openCandidates.prefix(3))
                if openCandidates.count == 1, let onlyOpen = openCandidates.first,
                   isHighConfidenceMatch(onlyOpen, for: command) {
                    let resolvedAction = action(
                        for: command,
                        task: onlyOpen.task,
                        completedForDate: completedForDate,
                        completedAtTime: completedAtTime,
                        notes: extractedNotes,
                        selectedCats: onlyOpen.selectedCats
                    )
                    return .confirmation(
                        TaskAssistantConfirmation(
                            title: confirmationTitle(for: command),
                            message: confirmationMessage(for: resolvedAction),
                            action: resolvedAction
                        )
                    )
                }
            }

            // Only a generic verb ("complete", "done") with no category verb: the user did not say
            // what to do with a specific task type, so a tie asks which task, like the no-command path.
            if explicitCommand == nil, hasCategoryVerbEvidence(in: taskAnalysis, tasks: tasks) == false {
                let choices = topCandidates.map { candidate in
                    TaskAssistantTaskChoice(task: candidate.task, selectedCats: candidate.selectedCats)
                }

                return .taskDisambiguation(
                    TaskAssistantTaskDisambiguation(
                        message: String(localized: .taskAssistantTaskDisambiguation),
                        choices: choices,
                        completedForDate: completedForDate,
                        completedAtTime: completedAtTime,
                        notes: extractedNotes
                    )
                )
            }

            let suggestions = topCandidates.map { candidate in
                TaskAssistantSuggestion(
                    title: candidate.task.title,
                    subtitle: candidate.task.assignedCatNames,
                    action: action(
                        for: command,
                        task: candidate.task,
                        completedForDate: completedForDate,
                        completedAtTime: completedAtTime,
                        notes: extractedNotes,
                        selectedCats: candidate.selectedCats
                    )
                )
            }

            return .clarification(
                TaskAssistantClarification(
                    message: clarificationMessage(for: command),
                    suggestions: suggestions
                )
            )
        }

        guard isOnlyNamedTask || isHighConfidenceMatch(bestCandidate, for: command) else {
            return unmatched()
        }

        let resolvedAction = action(
            for: command,
            task: bestCandidate.task,
            completedForDate: completedForDate,
            completedAtTime: completedAtTime,
            notes: extractedNotes,
            selectedCats: bestCandidate.selectedCats
        )

        return .confirmation(
            TaskAssistantConfirmation(
                title: confirmationTitle(for: command),
                message: confirmationMessage(for: resolvedAction),
                action: resolvedAction
            )
        )
    }

    /// Ranks tasks by name/cat match alone (no command yet), then either asks which task was
    /// meant or — once a single task is settled — hands back an `.intentSelection` for the
    /// caller to ask what to do with it. Reuses `.complete`'s clarification/confirmation
    /// thresholds since this is the same name-matching domain.
    /// The text names the task's thing: its whole title, or a word for its category. A word of a
    /// title alone does not count ("Feed Luna" holds the cat's name).
    private func names(_ task: CareTask, in analysis: QueryAnalysis) -> Bool {
        let words = tokenize(analysis.normalizedText)
        let title = tokenize(task.title)
        // A base form counts only as the whole word: "fed" names "feed", "baktım" is not "bakım".
        let isNamed = { (noun: String) in analysis.expandedTokens.contains(noun) || self.isNamed(noun, in: words) }
        if title.isEmpty == false, title.allSatisfy(isNamed) { return true }
        // Containers name no care: "su kabı", "kum kabı", "water bowl" and "litter box" differ by
        // their other word.
        return careNouns(for: task.category).contains(where: isNamed)
    }

    /// The words that name a category's thing. Containers name no care: "su kabı", "kum kabı",
    /// "water bowl" and "litter box" differ by their other word.
    private func careNouns(for category: CareTaskCategory) -> [String] {
        let containers: Set<String> = ["bowl", "box", "kabi", "fresh"]
        // "yemeg": "yemeğini". Meals name food, and ranking needs no extra weight for them.
        let meals = category == .feeding ? ["breakfast", "lunch", "dinner", "kibble", "yemeg"] : []
        return (categoryAliases(for: category).flatMap(tokenize) + meals).filter { containers.contains($0) == false }
    }

    /// Endings are allowed ("kumu", "meds"). "su" is too short for that: only its own forms.
    private func isNamed(_ noun: String, in words: [String]) -> Bool {
        if noun == "su" {
            return words.contains(where: ["su", "suyu", "suyun", "suyunu"].contains)
        }
        return words.contains { $0 == noun || tokensSharePrefix($0, noun) }
    }

    private func speaksOfTheCats(_ analysis: QueryAnalysis) -> Bool {
        analysis.normalizedText.contains("the cats")
            || tokenize(analysis.normalizedText).contains { $0.hasPrefix("kediler") }
    }

    private func hasVerb(for category: CareTaskCategory, in analysis: QueryAnalysis) -> Bool {
        let verbs = expand(tokens: taskVerbAliases(for: category).flatMap(tokenize), language: analysis.dominantLanguage)
        return analysis.expandedTokens.isDisjoint(with: verbs) == false
    }

    private func askWhichTask(
        _ candidates: [RankedTask],
        completedForDate: Date?,
        completedAtTime: TimeOfDay?,
        notes: String?
    ) -> Interpretation {
        .taskDisambiguation(
            TaskAssistantTaskDisambiguation(
                message: String(localized: .taskAssistantTaskDisambiguation),
                choices: candidates.prefix(3).map { TaskAssistantTaskChoice(task: $0.task, selectedCats: $0.selectedCats) },
                completedForDate: completedForDate,
                completedAtTime: completedAtTime,
                notes: notes
            )
        )
    }

    private func interpretWithoutCommand(
        analysis: QueryAnalysis,
        typed: String,
        isNarrowed: Bool,
        tasks: [CareTask],
        referenceDate: Date,
        completedForDate: Date?,
        completedAtTime: TimeOfDay?,
        notes: String?,
        mayRecord: (CareTask) -> Bool,
        listsTasks: Bool
    ) -> Interpretation {
        let ranked = rankedTasks(
            for: analysis,
            typed: typed,
            tasks: tasks,
            command: nil,
            referenceDate: referenceDate
        )
        var candidates = ranked.filter { mayRecord($0.task) }
        if candidates.isEmpty, ranked.count > 1 {
            candidates = ranked
        }

        // A report that fits no card still gets the tasks to pick from, the fitting one first.
        let taskList = { () -> Interpretation? in
            guard listsTasks, ranked.count > 1 else { return nil }
            let others = ranked.filter { other in candidates.contains { $0.task.id == other.task.id } == false }
            return askWhichTask(candidates + others, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: notes)
        }

        guard let bestCandidate = candidates.first, isEligibleMatch(bestCandidate, for: .complete) else {
            if let list = taskList() { return list }
            return isNarrowed && candidates.isEmpty == false
                ? askWhichTask(candidates, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: notes)
                : .assistantMessage(String(localized: .taskAssistantNoMatch))
        }

        let relevantCandidates = candidates.filter { candidate in
            candidate.explicitMatchScore >= minimumClarificationExplicitScore(for: .complete)
                && candidate.score >= minimumClarificationScore(for: .complete)
        }
        let topCandidates = Array(relevantCandidates.prefix(3))

        if shouldClarify(topCandidates, bestCandidate: bestCandidate, for: .complete) {
            let choices = topCandidates.map { candidate in
                TaskAssistantTaskChoice(task: candidate.task, selectedCats: candidate.selectedCats)
            }

            return .taskDisambiguation(
                TaskAssistantTaskDisambiguation(
                    message: String(localized: .taskAssistantTaskDisambiguation),
                    choices: choices,
                    completedForDate: completedForDate,
                    completedAtTime: completedAtTime,
                    notes: notes
                )
            )
        }

        guard isHighConfidenceMatch(bestCandidate, for: .complete) else {
            if let list = taskList() { return list }
            return isNarrowed
                ? askWhichTask(candidates, completedForDate: completedForDate, completedAtTime: completedAtTime, notes: notes)
                : .assistantMessage(String(localized: .taskAssistantNoMatch))
        }

        return .intentSelection(
            TaskAssistantIntentSelection(
                task: bestCandidate.task,
                selectedCats: bestCandidate.selectedCats,
                completedForDate: completedForDate,
                completedAtTime: completedAtTime,
                notes: notes
            )
        )
    }

    private func asksToPostpone(_ word: String) -> Bool {
        postponeWords.contains(word) || postponeStems.contains { word.hasPrefix($0) }
    }

    private func reportsCare(_ text: String, catNames: [String]) -> Bool {
        isQuestion(text, catNames: catNames) == false && TaskAssistantCareReport.reportsCare(in: careParts(of: text))
    }

    private func careParts(of text: String) -> [TaskAssistantCareReport] {
        TaskAssistantCareReport.parts(of: text).map { TaskAssistantCareReport(words: tokenize($0)) }
    }

    private func reportingParts(of text: String) -> [String] {
        TaskAssistantCareReport.parts(of: text)
            .filter { TaskAssistantCareReport(words: tokenize($0)).isPlainReport }
    }

    private func namesTwoDifferentDays(_ text: String) -> Bool {
        let words = tokenize(text)
        let today = words.contains { ["today", "tonight", "bugun"].contains($0) }
            || containsAny(words.joined(separator: " "), phrases: ["this morning", "this evening", "bu sabah", "bu aksam"])
        return today && words.contains { ["yesterday", "dun"].contains($0) }
    }

    /// An order to the app ("complete …", "… tamamla") with no past care verb.
    private func isClearOrder(_ text: String) -> Bool {
        let words = tokenize(text).filter { $0 != "please" }
        let isOrder = ["complete", "mark", "log", "finish"].contains(words.first ?? "")
            || ["tamamla", "bitir", "isaretle", "kaydet"].contains(words.last ?? "")
        return isOrder && TaskAssistantCareReport(words: words).pastVerbStems.isEmpty
            && words.contains(where: ["fed", "gave", "cleaned", "changed", "brushed"].contains) == false
    }

    /// Every word of the reporting clause is known. A clear order needs no such proof.
    private func isUnderstood(_ report: String, tasks: [CareTask]) -> Bool {
        if isClearOrder(report) { return true }
        let names = tasks.flatMap { $0.assignedCats.map(\.name) + [$0.assignedCaregiver?.name].compactMap(\.self) }
        let known = TaskAssistantKnownWords(titles: tasks.map { folded($0.title) }, names: names.map(folded))
        return known.understands(folded(report))
    }

    private func careTable(for text: String, tasks: [CareTask]) -> TaskAssistantCareTable {
        TaskAssistantCareTable(
            words: tokenize(text),
            tasks: tasks,
            titleWords: tokenize,
            catNames: Set(tasks.flatMap(\.assignedCats).flatMap { tokenize($0.name) })
        )
    }

    /// A sentence that reports care is never answered with "later".
    func refusesCloudPostpone(_ answer: Interpretation, typed: String, tasks: [CareTask]) -> Bool {
        let actions: [TaskAssistantAction] = switch answer {
        case .confirmation(let confirmation): [confirmation.action]
        case .clarification(let clarification): clarification.suggestions.map(\.action)
        case .taskDisambiguation, .intentSelection, .assistantMessage: []
        }
        guard actions.contains(where: { if case .postpone = $0 { true } else { false } }),
              TaskAssistantCareReport.isWithinLimits(typed) else { return false }
        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        return reportsCare(TaskAssistantPlainWording.apply(to: typed, catNames: catNames), catNames: catNames)
    }

    /// The gate every done card passes, asked here for a card the AI offers.
    func allowsDoneCard(
        for task: CareTask,
        typed: String,
        tasks: [CareTask],
        referenceDate: Date = Date()
    ) -> Bool {
        guard TaskAssistantCareReport.isWithinLimits(typed) else { return false }
        let catNames = tasks.flatMap(\.assignedCats).map(\.name)
        let text = TaskAssistantPlainWording.apply(to: typed, catNames: catNames)
        // The AI reads the whole text, so a "not" or "need" anywhere in it counts here.
        guard reportsCare(text, catNames: catNames),
              TaskAssistantCareReport(words: tokenize(text)).isNotDone == false,
              let clause = TaskAssistantCareReport.soleClause(of: typed, catNames: catNames),
              isUnsure(clause: clause, typed: typed, catNames: catNames, referenceDate: referenceDate) == false,
              asks(typed, catNames: catNames) == false,
              isDayUnread(typed: typed, tasks: tasks, referenceDate: referenceDate) == false,
              isCatUnclear(typed: typed, tasks: tasks) == false,
              TaskAssistantCareReport.saysTimeOfDay(typed) == false
                || TaskActionService.openOccurrence(of: task).map(Calendar.current.isDateInToday) != false,
              mentionedCatIDs(in: clause, tasks: tasks).isSubset(of: task.assignedCats.map(\.id)) else {
            return false
        }
        let report = TaskAssistantPlainWording.apply(to: clause, catNames: catNames)
        if isClearOrder(report) { return true }
        return namesTwoDifferentDays(report) == false
            && isUnderstood(report, tasks: tasks)
            && careTable(for: report, tasks: tasks).allows(task)
    }

    /// Whether the text asks instead of tells: a question mark, a Turkish question word or particle,
    /// or an English question opening (voice input and quick typing drop the mark).
    /// A word that is one of the cats' names (Kim, Mu, Mi) is read as the name, not as a question
    /// word, only where it shows as a name: with its apostrophe ("Mi'yi") or first in the text.
    /// A bare first "Kim" beside another cat's name asks who ("Kim besledi Luna'yı").
    func isQuestion(_ text: String, catNames: [String] = []) -> Bool {
        if text.hasSuffix("?") { return true }
        var words = tokenize(text)
        let opening = words.first
        let normalized = normalize(text)
        let names = Set(catNames.flatMap(tokenize))
        let namesAnotherCat = words.contains { $0 != "kim" && names.contains($0) }
        for name in names {
            // Read in the typed text: normalizing drops the apostrophe.
            let pattern = "\\b\(NSRegularExpression.escapedPattern(for: name))['’]"
            let hasApostrophe = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            let startsAsName = words.first == name && (name != "kim" || namesAnotherCat == false)
            guard hasApostrophe || startsAsName, let index = words.firstIndex(of: name) else { continue }
            words.remove(at: index)
        }
        let openings: Set<String> = ["was", "were", "is", "are", "did", "does", "has", "have", "when", "who", "what"]
        // The sentence's own first word: without the leading name, "Luna was fed" would open with "was".
        if let first = opening, openings.contains(first) { return true }
        if TaskAssistantCareReport.asksByWordOrder(words, catNames: names) { return true }
        // Normalized spellings: "kaçta" reads as "kacta", "mıyım" as "miyim".
        let questionWords: Set<String> = [
            "kim", "kacta", "mi", "mu", "miydi", "muydu", "midir", "mudur",
            "miyim", "muyum", "misin", "musun", "miyiz", "muyuz"
        ]
        if words.contains(where: questionWords.contains) { return true }
        // "kaç" asks how many, but "bir kaç" is "a few".
        let asksHowMany = words.indices.contains { words[$0] == "kac" && ($0 == 0 || words[$0 - 1] != "bir") }
        return asksHowMany || normalize(text).contains("ne zaman")
    }

    private func analyze(_ text: String) -> QueryAnalysis {
        let dominantLanguage = dominantLanguage(in: text)
        let normalizedText = normalize(text)
        let tokens = tokenize(text)
        let significantTokens = tokens.filter { token in
            isSignificantToken(token, language: dominantLanguage)
        }

        return QueryAnalysis(
            normalizedText: normalizedText,
            dominantLanguage: dominantLanguage,
            significantTokens: significantTokens,
            // A past form ("verildi", "doyuruldu") counts as its verb.
            expandedTokens: expand(tokens: significantTokens, language: dominantLanguage)
                .union(TaskAssistantCareReport(words: tokens).pastVerbStems),
            phrases: phrases(from: significantTokens),
            completionTime: detectCompletionTime(in: text)
        )
    }

    /// A clock time the user stated, in the raw `text`, and only with a time marker: a colon ("9:30"),
    /// "at"/"saat" ("at 9", "saat 9", "saat 21.30"), am/pm ("9 pm"), or Turkish "sabah"/"akşam".
    /// A bare dotted number ("21.30", "0.25 ml") is a time only right after "at"/"saat".
    /// A comma is the Turkish decimal mark ("1,5 ml"), never a time separator.
    /// This is when the care was done, not a duration: "saat 9" is nine o'clock, while the
    /// postpone reader takes "9 saat" as nine hours.
    private func detectCompletionTime(in text: String) -> TimeOfDay? {
        // Hour, minute (optional) and am/pm (optional) capture groups, by pattern.
        let patterns: [(pattern: String, hasMinute: Bool)] = [
            ("(?<![\\d:.])(\\d{1,2}):(\\d{2})(?![\\d:.]|,\\d)\\s*(am|pm)?", true),
            ("\\b(?:at|saat)\\s+(\\d{1,2})[:.](\\d{2})(?![\\d:.]|,\\d)\\s*(am|pm)?", true),
            ("\\b(?:at|saat)\\s+(\\d{1,2})(?![\\d:.]|,\\d)\\s*(am|pm)?", false),
            ("(?<![\\d:.])(\\d{1,2})\\s*(am|pm)\\b", false)
        ]
        let lowered = text.lowercased()
        if let periodTime = detectTurkishPeriodTime(in: lowered) {
            switch periodTime {
            case .exact(let time): return time
            // The generic clock parser would otherwise accept the number without its qualifier.
            case .nonExact: return nil
            }
        }
        let range = NSRange(lowered.startIndex..<lowered.endIndex, in: lowered)

        for (pattern, hasMinute) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: lowered, range: range),
                  let hourRange = Range(match.range(at: 1), in: lowered),
                  var hour = Int(lowered[hourRange]) else { continue }

            var minute = 0
            if hasMinute {
                guard let minuteRange = Range(match.range(at: 2), in: lowered),
                      let value = Int(lowered[minuteRange]) else { continue }
                minute = value
            }
            let meridiemGroup = hasMinute ? 3 : 2
            if let meridiemRange = Range(match.range(at: meridiemGroup), in: lowered) {
                let isPM = lowered[meridiemRange] == "pm"
                guard (1...12).contains(hour) else { continue }
                if isPM, hour < 12 { hour += 12 }
                if isPM == false, hour == 12 { hour = 0 }
            }
            if let time = TimeOfDay(hour: hour, minute: minute) {
                return time
            }
        }
        return nil
    }

    /// Treat an adjoining period as 12-hour notation for hours 1–11, unless an initial zero or
    /// am/pm explicitly makes it a different clock notation. A dotted time still needs "saat".
    /// Without "saat" or minutes, require a time suffix ("9'da") or a phrase boundary ("… akşam 9").
    /// An adjoining before/after/approximate qualifier is not an exact time.
    private func detectTurkishPeriodTime(in text: String) -> TurkishPeriodTime? {
        let pattern = #"\b(ak[şs]am|sabah)\s+(?:(saat)\s+)?([0-9]{1,2})(?:([.:])([0-9]{2}))?"#
            + #"(?![\w:]|[.,][0-9]|\s*(?:am|pm)\b)"#
            + #"(?:\s*(['’](?:[dt][ae]n|[ae])\b|(?:[öo]nce|sonra|civar[ıi](?:nda)?|sular[ıi]nda|gibi)\b)"#
            + #"|(['’](?:[dt][ae])\b|(?=\s*[,.;!?]|\s*$)))?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for match in regex.matches(in: text, range: range) {
            func capture(_ index: Int) -> Substring? {
                Range(match.range(at: index), in: text).map { text[$0] }
            }

            let hasSaat = capture(2) != nil
            let separator = capture(4)
            guard separator != "." || hasSaat else { continue }
            if capture(6) != nil { return .nonExact }

            guard hasSaat || separator == ":" || capture(7) != nil,
                  let period = capture(1),
                  let statedHour = capture(3),
                  statedHour.first != "0",
                  let hour = Int(statedHour),
                  (1...11).contains(hour) else { continue }

            if let time = TimeOfDay(
                hour: period == "sabah" ? hour : hour + 12,
                minute: capture(5).flatMap { Int($0) } ?? 0
            ) {
                return .exact(time)
            }
        }
        return nil
    }

    private func action(
        for command: Command,
        task: CareTask,
        completedForDate: Date?,
        completedAtTime: TimeOfDay?,
        notes: String?,
        selectedCats: [Cat]
    ) -> TaskAssistantAction {
        switch command {
        case .complete:
            return .complete(
                task: task,
                completedForDate: completedForDate,
                completedAtTime: completedAtTime,
                notes: notes,
                cats: selectedCats
            )
        case .postpone(let minutes):
            return .postpone(task: task, minutes: minutes)
        case .open:
            return .open(task: task)
        }
    }

    /// `command` is `nil` when no action verb was detected yet — every task is eligible
    /// (status-based restrictions apply later, once an intent is actually chosen) and the
    /// completion-verb scoring bonus below is skipped (there is no verb to match).
    private func rankedTasks(
        for analysis: QueryAnalysis,
        typed: String,
        tasks: [CareTask],
        command: Command?,
        referenceDate: Date
    ) -> [RankedTask] {
        let mentionedCatIDs = mentionedCatIDs(in: typed, tasks: tasks)
        let allCatsRequested = requestsAllCats(in: analysis)

        return tasks.compactMap { task in
            if let command, supports(command, for: task, referenceDate: referenceDate) == false { return nil }
            // A task without the named cat is out.
            guard mentionedCatIDs.isEmpty || task.assignedCats.contains(where: { mentionedCatIDs.contains($0.id) }) else { return nil }

            let normalizedTitle = normalize(task.title)
            let titleTokens = tokenize(task.title).filter { isSignificantToken($0, language: analysis.dominantLanguage) }
            let titleExpandedTokens = expand(tokens: titleTokens, language: analysis.dominantLanguage)
            let titlePhrases = phrases(from: titleTokens)

            let aliasTerms = taskAliases(for: task)
            let aliasTokens = aliasTerms.flatMap(tokenize)
            let aliasExpandedTokens = expand(tokens: aliasTokens, language: analysis.dominantLanguage)
            let verbAliasTokens = taskVerbAliases(for: task.category).flatMap(tokenize)
            let verbAliasExpandedTokens = expand(tokens: verbAliasTokens, language: analysis.dominantLanguage)
            let aliasPhrases = Set(aliasTerms.compactMap { term in
                let normalizedTerm = normalize(term)
                return normalizedTerm.contains(" ") ? normalizedTerm : nil
            })

            let selectedCats = selectedCats(
                for: task,
                mentionedCatIDs: mentionedCatIDs,
                allCatsRequested: allCatsRequested
            )

            var score = 0
            var explicitMatchScore = 0

            if analysis.normalizedText.contains(normalizedTitle) {
                score += 90
                explicitMatchScore += 70
            }

            let exactTitleOverlap = analysis.expandedTokens.intersection(titleExpandedTokens)
            score += exactTitleOverlap.count * 18
            explicitMatchScore += exactTitleOverlap.count * 14

            let exactAliasOverlap = analysis.expandedTokens.intersection(aliasExpandedTokens)
            score += exactAliasOverlap.count * 12
            explicitMatchScore += exactAliasOverlap.count * 8

            let titlePhraseOverlap = analysis.phrases.intersection(titlePhrases)
            score += titlePhraseOverlap.count * 24
            explicitMatchScore += titlePhraseOverlap.count * 18

            let aliasPhraseOverlap = analysis.phrases.intersection(aliasPhrases)
            score += aliasPhraseOverlap.count * 18
            explicitMatchScore += aliasPhraseOverlap.count * 12

            // Completion verbs ("fed", "besle") are strong category evidence, but generic
            // verbs ("done", "finish") on .general tasks must not manufacture a match.
            if case .complete? = command,
               task.category != .general,
               analysis.expandedTokens.isDisjoint(with: verbAliasExpandedTokens) == false {
                score += 24
                explicitMatchScore += 16
            }

            let titlePrefixMatches = prefixMatchCount(
                queryTokens: analysis.significantTokens,
                targetTokens: titleTokens,
                excluding: exactTitleOverlap
            )
            score += titlePrefixMatches * 12
            explicitMatchScore += titlePrefixMatches * 9

            let aliasPrefixMatches = prefixMatchCount(
                queryTokens: analysis.significantTokens,
                targetTokens: aliasTokens,
                excluding: exactAliasOverlap
            )
            score += aliasPrefixMatches * 7
            explicitMatchScore += aliasPrefixMatches * 5

            if !selectedCats.isEmpty {
                let catMatchScore = selectedCats.count == task.assignedCats.count ? 22 : 16
                score += catMatchScore
                explicitMatchScore += catMatchScore
            }

            if let dueDate = task.activeDueDate {
                if task.isOverdue(at: referenceDate) {
                    score += 16
                } else if Calendar.current.isDate(dueDate, inSameDayAs: referenceDate) {
                    score += 10
                } else if let twoDaysAhead = Calendar.current.date(byAdding: .day, value: 2, to: referenceDate),
                          dueDate <= twoDaysAhead {
                    score += 4
                }
            }

            return RankedTask(
                task: task,
                score: score,
                explicitMatchScore: explicitMatchScore,
                selectedCats: selectedCats
            )
        }
        .sorted { first, second in
            if first.score == second.score {
                if first.explicitMatchScore == second.explicitMatchScore {
                    return first.task.updatedAt > second.task.updatedAt
                }
                return first.explicitMatchScore > second.explicitMatchScore
            }
            return first.score > second.score
        }
    }

    private func supports(_ command: Command, for task: CareTask, referenceDate: Date) -> Bool {
        switch command {
        case .complete:
            // A one-time task done today stays findable, so the chat can say it is already done.
            return task.status != .completed || task.isRecurring
                || task.isCompletedToday(referenceDate: referenceDate)
        case .postpone:
            return task.status != .completed || task.isRecurring
        case .open:
            return true
        }
    }

    /// Only the postpone/open aliases — returns `nil` (instead of defaulting to `.complete`)
    /// when the text carries no explicit command keyword at all.
    private func detectExplicitCommand(in analysis: QueryAnalysis, isReport: Bool) -> Command? {
        let normalizedText = analysis.normalizedText
        // "later than usual" compares, it does not ask to be reminded later.
        let words = tokenize(normalizedText.replacingOccurrences(of: "later than", with: ""))

        // In a report, "reminder" or "ertelemeden" only mentions a reminder; an order still counts.
        if words.contains(where: { isReport ? postponeOrders.contains($0) : asksToPostpone($0) }) {
            return .postpone(minutes: detectDuration(in: normalizedText) ?? 30)
        }

        // In a report "aç" means hungry ("Luna aç, mama verdim").
        if words.contains(where: { openWords.contains($0) && (isReport && $0 == "ac") == false }) {
            return .open
        }

        return nil
    }

    /// Whether the text contains a completion verb ("fed", "done", "cleaned", …) tied to any
    /// candidate task's category — evidence the user meant `.complete` even without an
    /// explicit open/postpone keyword. The generic verbs ("complete", "done", "tamamla", …) count
    /// for every category: they only pick `.complete` as the command, and ranking still needs the
    /// text to name a task before anything matches.
    private func hasCompletionVerbEvidence(in analysis: QueryAnalysis, tasks: [CareTask]) -> Bool {
        hasCategoryVerbEvidence(in: analysis, tasks: tasks) || hasGenericCompletionVerb(in: analysis)
    }

    private func hasCategoryVerbEvidence(in analysis: QueryAnalysis, tasks: [CareTask]) -> Bool {
        let categories = Set(tasks.map(\.category)).subtracting([.general])

        return categories.contains { category in
            let verbTokens = taskVerbAliases(for: category).flatMap(tokenize)
            let expandedVerbTokens = expand(tokens: verbTokens, language: analysis.dominantLanguage)
            return analysis.expandedTokens.isDisjoint(with: expandedVerbTokens) == false
        }
    }

    private func hasGenericCompletionVerb(in analysis: QueryAnalysis) -> Bool {
        // "done" is a helper word, so it never reaches `significantTokens`; read the raw tokens.
        let genericVerbTokens = taskVerbAliases(for: .general).flatMap(tokenize)
        let expandedGenericTokens = expand(tokens: genericVerbTokens, language: analysis.dominantLanguage)
        let words = tokenize(analysis.normalizedText)
        let queryTokens = expand(tokens: words, language: analysis.dominantLanguage)
            .union(TaskAssistantCareReport(words: words).pastVerbStems)
        return queryTokens.isDisjoint(with: expandedGenericTokens) == false
    }

    private func detectDuration(in normalizedText: String) -> Int? {
        let minutePatterns = [
            "(\\d+)\\s*(min|mins|minute|minutes|dk|dakika)",
            "(\\d+)\\s*(hr|hrs|hour|hours|saat)"
        ]

        for pattern in minutePatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(normalizedText.startIndex..<normalizedText.endIndex, in: normalizedText)

            guard let match = regex.firstMatch(in: normalizedText, range: range),
                  let valueRange = Range(match.range(at: 1), in: normalizedText),
                  let number = Int(normalizedText[valueRange]) else {
                continue
            }
            // Bounded before the multiplication below.
            let value = min(number, 100_000)

            if pattern.contains("hour") || pattern.contains("saat") || pattern.contains("hr") {
                return value * 60
            }

            return value
        }

        return nil
    }

    private func detectCompletionDate(in analysis: QueryAnalysis, referenceDate: Date) -> Date? {
        let calendar = Calendar.current
        let normalizedText = analysis.normalizedText

        if containsAny(normalizedText, phrases: ["yesterday", "dun", "dün"]) {
            return calendar.date(byAdding: .day, value: -1, to: referenceDate)
        }

        if containsAny(
            normalizedText,
            phrases: ["today", "tonight", "this morning", "this evening", "bugun", "bugün", "bu sabah", "bu aksam", "bu akşam"]
        ) {
            return referenceDate
        }

        return nil
    }

    private func notes(in text: String) -> String? {
        let separators = ["note:", "notes:", "because", "çünkü", "cunku", "not:"]

        for separator in separators {
            if let range = text.range(of: separator, options: [.caseInsensitive, .diacriticInsensitive]) {
                let note = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                return note.isEmpty ? nil : note
            }
        }

        return nil
    }

    private func selectedCats(
        for task: CareTask,
        mentionedCatIDs: Set<UUID>,
        allCatsRequested: Bool
    ) -> [Cat] {
        guard !task.assignedCats.isEmpty else { return [] }

        if allCatsRequested {
            return task.assignedCats
        }

        return task.assignedCats.filter { cat in
            mentionedCatIDs.contains(cat.id)
        }
    }

    /// Cats named in the typed text, as whole words with their endings. Never read in rewritten
    /// text: "fırçaladım" rewrites to "taradım", which holds no cat called Tara.
    private func mentionedCatIDs(in typed: String, tasks: [CareTask]) -> Set<UUID> {
        let words = nameWords(String(TaskAssistantCareReport.withoutNote(typed)))
        return Set(tasks.flatMap(\.assignedCats).filter { cat in
            let name = nameWords(cat.name)
            guard let last = name.last, words.count >= name.count else { return false }
            return (0...(words.count - name.count)).contains { start in
                let end = start + name.count - 1
                return Array(words[start..<end]) == Array(name.dropLast())
                    && TaskAssistantCareTable.word(words[end], is: last)
            }
        }.map(\.id))
    }

    private func nameWords(_ text: String) -> [String] {
        folded(text).split { $0.isLetter == false && $0.isNumber == false }.map(String.init)
    }

    private func requestsAllCats(in analysis: QueryAnalysis) -> Bool {
        containsAny(
            analysis.normalizedText,
            phrases: ["all cats", "every cat", "tum kediler", "tüm kediler", "hepsi", "all of them"]
        )
    }

    private func minimumClarificationScore(for command: Command) -> Int {
        switch command {
        case .open:
            return 18
        case .complete, .postpone:
            return 22
        }
    }

    private func minimumClarificationExplicitScore(for command: Command) -> Int {
        switch command {
        case .open:
            return 8
        case .complete, .postpone:
            return 10
        }
    }

    private func minimumConfirmationScore(for command: Command) -> Int {
        switch command {
        case .open:
            return 40
        case .postpone:
            return 40
        case .complete:
            return 44
        }
    }

    private func minimumConfirmationExplicitScore(for command: Command) -> Int {
        switch command {
        case .open:
            return 18
        case .complete, .postpone:
            return 22
        }
    }

    private func minimumScoreGap(for command: Command) -> Int {
        switch command {
        case .open:
            return 8
        case .complete, .postpone:
            return 10
        }
    }

    private func minimumExplicitGap(for command: Command) -> Int {
        switch command {
        case .open:
            return 4
        case .complete, .postpone:
            return 6
        }
    }

    private func isEligibleMatch(_ candidate: RankedTask, for command: Command) -> Bool {
        candidate.explicitMatchScore >= minimumClarificationExplicitScore(for: command)
            && candidate.score >= minimumClarificationScore(for: command)
    }

    private func isHighConfidenceMatch(_ candidate: RankedTask, for command: Command) -> Bool {
        candidate.explicitMatchScore >= minimumConfirmationExplicitScore(for: command)
            && candidate.score >= minimumConfirmationScore(for: command)
    }

    private func shouldClarify(
        _ candidates: [RankedTask],
        bestCandidate: RankedTask,
        for command: Command
    ) -> Bool {
        guard candidates.count > 1 else { return false }
        guard let secondCandidate = candidates.dropFirst().first else { return false }

        if bestCandidate.score < minimumConfirmationScore(for: command) {
            return true
        }

        let scoreGap = bestCandidate.score - secondCandidate.score
        let explicitGap = bestCandidate.explicitMatchScore - secondCandidate.explicitMatchScore

        return scoreGap < minimumScoreGap(for: command) || explicitGap < minimumExplicitGap(for: command)
    }

    private func confirmationTitle(for command: Command) -> String {
        TaskAssistantResponseFormatting.confirmationTitle(for: command.kind)
    }

    private func clarificationMessage(for command: Command) -> String {
        TaskAssistantResponseFormatting.clarificationMessage(for: command.kind)
    }

    private func confirmationMessage(for action: TaskAssistantAction) -> String {
        TaskAssistantResponseFormatting.confirmationMessage(for: action)
    }

    private func dominantLanguage(in text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)

        if let dominantLanguage = recognizer.dominantLanguage,
           dominantLanguage == .turkish || dominantLanguage == .english {
            return dominantLanguage
        }

        return .english
    }

    private func tokenize(_ text: String) -> [String] {
        let normalizedText = normalize(text)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = normalizedText

        var tokens: [String] = []
        tokenizer.enumerateTokens(in: normalizedText.startIndex..<normalizedText.endIndex) { range, _ in
            let token = normalizedText[range].trimmingCharacters(in: .punctuationCharacters)
            if !token.isEmpty {
                tokens.append(String(token))
            }
            return true
        }

        return tokens
    }

    private func normalize(_ text: String) -> String {
        folded(text)
            .replacingOccurrences(of: "[^a-z0-9\\s]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Lowercase with Turkish letters folded; punctuation stays.
    private func folded(_ text: String) -> String {
        let mappedText = text
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "ş", with: "s")
            .replacingOccurrences(of: "Ş", with: "s")
            .replacingOccurrences(of: "ğ", with: "g")
            .replacingOccurrences(of: "Ğ", with: "g")
            .replacingOccurrences(of: "ü", with: "u")
            .replacingOccurrences(of: "Ü", with: "u")
            .replacingOccurrences(of: "ö", with: "o")
            .replacingOccurrences(of: "Ö", with: "o")
            .replacingOccurrences(of: "ç", with: "c")
            .replacingOccurrences(of: "Ç", with: "c")

        return mappedText.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    private func isSignificantToken(_ token: String, language: NLLanguage) -> Bool {
        guard token.count > 1 else { return false }
        guard Int(token) == nil else { return false }
        return !helperWords(for: language).contains(token)
    }

    private func helperWords(for language: NLLanguage) -> Set<String> {
        let commonWords: Set<String> = [
            "the", "a", "an", "please", "me", "my", "for", "to", "with", "and", "it",
            "i", "we", "you", "this", "that", "these", "those", "just", "about", "of",
            "bir", "bu", "beni", "bana", "icin", "ile", "ve", "da",
            "de", "mi", "mu", "ben", "biz", "sen", "siz", "onu", "bunu"
        ]

        let englishWords: Set<String> = [
            "can", "could", "would", "should", "is", "are", "was", "were", "be", "been",
            "do", "did", "does", "done", "mark", "task", "tasks", "their",
            "them", "all", "again", "later", "today", "yesterday"
        ]

        let turkishWords: Set<String> = [
            "gorev", "tamam", "olarak", "sonra", "bugun",
            "dun", "icin", "tum", "hepsi", "olan", "olanlari"
        ]

        switch language {
        case .turkish:
            return commonWords.union(turkishWords)
        default:
            return commonWords.union(englishWords)
        }
    }

    private func expand(tokens: [String], language: NLLanguage) -> Set<String> {
        Set(tokens.flatMap { token in
            tokenVariants(for: token, language: language)
        })
    }

    private func tokenVariants(for token: String, language: NLLanguage) -> Set<String> {
        guard token.count > 2 else { return [token] }

        var variants: Set<String> = [token]

        if let baseForm = englishIrregularBaseForms[token] {
            variants.insert(baseForm)
        }

        let suffixes = language == .turkish ? turkishSuffixes : englishSuffixes

        for suffix in suffixes where token.hasSuffix(suffix) && token.count - suffix.count >= 3 {
            let stripped = String(token.dropLast(suffix.count))
            variants.insert(stripped)
        }

        return variants
    }

    private func phrases(from tokens: [String]) -> Set<String> {
        guard tokens.count >= 2 else { return [] }

        var result: Set<String> = []

        for size in 2...min(3, tokens.count) {
            for startIndex in 0...(tokens.count - size) {
                let phrase = tokens[startIndex..<(startIndex + size)].joined(separator: " ")
                result.insert(phrase)
            }
        }

        return result
    }

    private func prefixMatchCount(
        queryTokens: [String],
        targetTokens: [String],
        excluding exactMatches: Set<String>
    ) -> Int {
        let excludedTokens = Set(exactMatches)

        return queryTokens.reduce(into: 0) { count, queryToken in
            guard excludedTokens.contains(queryToken) == false else { return }

            if targetTokens.contains(where: { targetToken in
                excludedTokens.contains(targetToken) == false && tokensSharePrefix(queryToken, targetToken)
            }) {
                count += 1
            }
        }
    }

    private func tokensSharePrefix(_ lhs: String, _ rhs: String) -> Bool {
        guard lhs != rhs else { return false }
        guard min(lhs.count, rhs.count) >= 3 else { return false }

        return lhs.hasPrefix(rhs) || rhs.hasPrefix(lhs)
    }

    private func matchesAlias(in analysis: QueryAnalysis, aliases: [String]) -> Bool {
        let aliasTokens = Set(aliases.flatMap(tokenize))
        return analysis.expandedTokens.isDisjoint(with: aliasTokens) == false
    }

    private func taskAliases(for task: CareTask) -> [String] {
        categoryAliases(for: task.category) + taskVerbAliases(for: task.category)
    }

    private func categoryAliases(for category: CareTaskCategory) -> [String] {
        switch category {
        case .feeding:
            return ["feed", "feeding", "food", "meal", "mama", "besle", "beslenme", "yemek"]
        case .water:
            return ["water", "fresh water", "su", "water bowl", "su kabi", "drink"]
        case .medication:
            return ["medication", "medicine", "med", "pill", "tablet", "drops", "damla", "ilac", "hap", "tedavi"]
        case .grooming:
            return ["groom", "brush", "comb", "bakim", "tara", "fircala", "fircala"]
        case .health:
            return ["health", "check", "monitor", "saglik", "kontrol", "muayene"]
        case .exercise:
            return ["play", "exercise", "toy", "oyun", "egzersiz", "hareket"]
        case .litter:
            return ["litter", "litter box", "tray", "box", "kum", "kum kabi", "tuvalet"]
        case .vet:
            return ["vet", "veterinarian", "appointment", "veteriner", "randevu", "doktor"]
        case .general:
            return ["task", "care", "bakim", "general", "genel"]
        }
    }

    private func taskVerbAliases(for category: CareTaskCategory) -> [String] {
        switch category {
        case .feeding:
            return ["fed", "serve", "gave food", "besle", "yedir", "doyur", "ver", "verdim"]
        case .water:
            return ["fill", "refill", "freshen", "wash", "rinse", "clean", "tazele", "yika", "yikadim"]
        case .medication:
            return ["give medicine", "administer", "dose", "ilac ver", "uygula", "verdim"]
        case .grooming:
            return ["brush", "comb", "clean", "tara", "taradim", "temizle"]
        case .health:
            return ["check", "inspect", "monitor", "kontrol et", "gozlemle", "baktim"]
        case .exercise:
            return ["play", "exercise", "move", "oyna", "oynadim", "kostur"]
        case .litter:
            return ["clean", "change", "replace", "scoop", "temizle", "degis", "degistir", "degistirdim"]
        case .vet:
            return ["visit", "book", "schedule", "git", "ayarla", "planla"]
        case .general:
            return ["complete", "done", "finish", "tamamla", "bitir", "yaptim"]
        }
    }

    private func containsAny(_ text: String, phrases: [String]) -> Bool {
        phrases.contains { phrase in
            text.contains(normalize(phrase))
        }
    }

    private let englishIrregularBaseForms: [String: String] = [
        "fed": "feed",
        "gave": "give",
        "ate": "eat",
        "drank": "drink",
        "took": "take"
    ]
    /// A word that starts with one of these asks to postpone or to be reminded, whatever its ending
    /// ("reminder", "hatırlatıcı", "erteleyiver"), so it is never read as a report of care.
    private let postponeStems = ["remind", "snooze", "postpone", "hatirlat", "ertele"]
    /// These count only as whole words.
    private let postponeWords: Set<String> = ["later", "sonra", "sonraya"]
    /// The forms that order a reminder or a delay even inside a report ("I fed Luna, remind me later").
    private let postponeOrders: Set<String> = [
        "remind", "snooze", "postpone", "later", "sonra", "sonraya",
        "hatirlat", "hatirlatin", "hatirlatir", "hatirlatsana",
        "ertele", "erteleyin", "erteler", "ertelesene", "erteleyiver"
    ]
    /// Whole words only ("aç" is not inside "ilaç"). The Turkish ones are listed with the endings
    /// that still ask for something, in their normalized spelling.
    private let openWords: Set<String> = [
        "open", "opens", "opening", "show", "shows", "view", "details", "detail", "aciver", "gosteriver",
        "ac", "acin", "aciniz", "acsana", "acar", "acarsin", "acabilir", "acabilirsin", "acalim", "acayim",
        "goster", "gosterin", "gosteriniz", "gostersene", "gosterir", "gosterirsin",
        "gosterebilir", "gosterebilirsin", "gosterelim",
        "incele", "inceleyin", "inceleyiniz", "incelesene", "inceler", "incelersin",
        "inceleyebilir", "inceleyebilirsin", "inceleyelim"
    ]
    private let englishSuffixes = ["ing", "ed", "es", "s", "d"]
    private let turkishSuffixes = [
        "lerini", "larini", "lerden", "lardan", "lerin", "larin", "leri", "lari",
        "lere", "lara", "ler", "lar", "unu", "ini", "ni", "nu", "de", "da", "te", "ta",
        "dim", "dum", "tim", "tum", "dir", "tir", "di", "du", "ti", "tu", "mis", "mus", "yor",
        // Passive past: "beslendi" (was fed), "temizlendi" (was cleaned).
        "ndi"
    ]
}
