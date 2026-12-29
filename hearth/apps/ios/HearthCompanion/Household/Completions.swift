/// Today, Chores and both routines complete the same occurrence. A linked
/// step without an occurrence must never become a separate routine tick.
extension Household {
    func toggleChore(id: String, completion: String?, requestID: String) async throws {
        guard enabled.chores else { throw HouseholdError.disabled }
        guard id.isHearthID else { throw HouseholdError.invalidInput }
        let path = "/chore-occurrences/\(id)"
        if let completion {
            try await save(
                path + "/completion-reversals",
                Wire.CompletionReversalRequest(requestId: requestID, completionId: completion))
        } else {
            try await save(path + "/completions", Wire.PhoneCommand(requestId: requestID))
        }
    }

    func toggleStep(
        _ step: Wire.MorningProgress, member: String, view: Wire.MorningOverview,
        afternoon: Bool, requestID: String
    ) async throws {
        guard afternoon ? enabled.afternoonRoutine : enabled.morningRoutine else {
            throw HouseholdError.disabled
        }
        guard view.householdId == context.admin.household.id, view.localDate == clock.today,
            let profile = view.profileId
        else { throw HouseholdError.conflict }
        if let chore = step.chore {
            guard !chore.locked else { throw HouseholdError.notAllowed }
            guard step.choreTemplateId != nil, step.isCompleted == (chore.completionId != nil)
            else { throw HouseholdError.conflict }
            try await toggleChore(
                id: chore.occurrenceId, completion: chore.completionId, requestID: requestID)
            return
        }
        guard step.choreTemplateId == nil else { throw HouseholdError.conflict }
        let path = afternoon ? "/afternoon-routine" : "/morning-routine"
        let body = Wire.SetMorningCompletion(
            requestId: requestID, localDate: view.localDate, memberId: member,
            stepId: step.id, settingsRevision: view.settingsRevision, expectedVersion: step.version,
            isCompleted: !step.isCompleted, profileId: profile)
        try await save(path + "/completion", body, method: "PUT")
    }
}
