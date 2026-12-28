import Foundation

struct JiraConnectionConfiguration: Equatable {
    let baseURL: URL
    let email: String
    let apiToken: String

    var isComplete: Bool {
        !email.isEmpty && !apiToken.isEmpty
    }
}

struct JiraExportConfiguration: Equatable {
    let baseURL: URL
    let email: String
    let apiToken: String
    let projectID: String?
    let projectKey: String
    let issueTypeID: String
    let issueTypeName: String

    init(
        baseURL: URL,
        email: String,
        apiToken: String,
        projectID: String? = nil,
        projectKey: String,
        issueTypeID: String = "",
        issueTypeName: String? = nil,
        issueType: String? = nil
    ) {
        self.baseURL = baseURL
        self.email = email
        self.apiToken = apiToken
        self.projectID = projectID
        self.projectKey = projectKey
        self.issueTypeID = issueTypeID
        self.issueTypeName = issueTypeName ?? issueType ?? ""
    }

    var isComplete: Bool {
        !email.isEmpty
            && !apiToken.isEmpty
            && !projectKey.isEmpty
            && !(issueTypeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 && issueTypeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var targetIdentity: String {
        "\(normalizedProjectID ?? projectKey.uppercased())::\(normalizedIssueTypeID ?? normalizedIssueTypeName)"
    }

    /// The page of an issue on this server.
    func issueURL(for key: String) -> URL {
        baseURL.appending(path: "browse/\(key)")
    }

    /// The issue was created under another address. That can be another server with a project of
    /// the same key, or this one under a new address, so only a lookup tells whether it is here.
    func isUnderAnotherAddress(_ receipt: ExportReceipt) -> Bool {
        guard receipt.state == .succeeded, let key = receipt.remoteIdentifier, let url = receipt.remoteURL else {
            return false
        }
        return url.absoluteString.caseInsensitiveCompare(issueURL(for: key).absoluteString) != .orderedSame
    }

    var exportTarget: TrackerExportTarget {
        let projects = [normalizedProjectID, projectKey.uppercased()].compactMap { $0 }
        let issueTypes = [normalizedIssueTypeID, normalizedIssueTypeName].compactMap { $0 }
        let displayedIssueType = issueTypeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return TrackerExportTarget(
            destination: .jira,
            identity: targetIdentity,
            knownIdentities: Set(projects.flatMap { project in issueTypes.map { "\(project)::\($0)" } }),
            name: displayedIssueType.isEmpty ? projectKey : "\(projectKey) (\(displayedIssueType))",
            container: projectKey,
            hasTrackerIDs: normalizedProjectID != nil && normalizedIssueTypeID != nil
        )
    }

    private var normalizedProjectID: String? {
        projectID?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private var normalizedIssueTypeID: String? {
        issueTypeID.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    private var normalizedIssueTypeName: String {
        issueTypeName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .nilIfEmpty
            ?? "unknown"
    }

    var issueExportTarget: JiraIssueExportTarget {
        JiraIssueExportTarget(
            projectID: projectID,
            projectKey: projectKey,
            issueTypeID: issueTypeID,
            issueTypeName: issueTypeName
        )
    }
}

struct JiraProjectOption: Equatable, Identifiable {
    let projectID: String
    let key: String
    let name: String

    init(projectID: String? = nil, key: String, name: String) {
        self.projectID = projectID ?? key
        self.key = key
        self.name = name
    }

    var id: String { projectID }

    var displayLabel: String {
        "\(key) - \(name)"
    }
}

struct JiraIssueTypeOption: Equatable, Identifiable {
    let id: String
    let name: String
}

