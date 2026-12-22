import OobloCore

extension GitHubActivityMetadata {
    static let fields = [
        ActivityField(id: "repository", name: "Repository") { ($0.activityMetadata as? Self)?.repository },
        ActivityField(id: "reference", name: "Reference") { ($0.activityMetadata as? Self)?.reference },
        ActivityField(id: "subject_type", name: "Subject Type", choices: GitHubSubjectKind.allCases.map(\.rawValue)) {
            ($0.activityMetadata as? Self)?.subjectType
        },
        ActivityField(
            id: "reason", name: "Reason",
            choices: [
                "agent_session_finished", "approval_requested", "assign", "author", "ci_activity", "comment",
                "invitation", "manual", "member_feature_requested", "mention", "review_requested",
                "security_advisory_credit", "security_alert", "state_change", "subscribed", "team_mention",
            ]
        ) {
            ($0.activityMetadata as? Self)?.reason
        },
    ]
}
