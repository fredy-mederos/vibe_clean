import Foundation

/// What a project is and how active it is, read from its own files and git history.
/// The activity is always computed here; a language model may only describe what the project is.
public struct ProjectProfile: Sendable, Hashable, Codable {
    public var name: String
    /// "Next.js", "Flutter", "Android", "Xcode"...
    public var stack: String?
    /// The project's own description (package.json, pubspec.yaml or the README), when it isn't template text.
    public var description: String?
    public var lastCommit: Date?
    public var lastCommitSubject: String?
    public var commitCount: Int?
    /// Only worth asking a model when there's a description to condense or translate. Set by the profiler, which
    /// reads the description's language.
    public var wantsModelSummary: Bool

    public init(
        name: String,
        stack: String? = nil,
        description: String? = nil,
        lastCommit: Date? = nil,
        lastCommitSubject: String? = nil,
        commitCount: Int? = nil,
        wantsModelSummary: Bool = false
    ) {
        self.name = name
        self.stack = stack
        self.description = description
        self.lastCommit = lastCommit
        self.lastCommitSubject = lastCommitSubject
        self.commitCount = commitCount
        self.wantsModelSummary = wantsModelSummary
    }

    /// Profiles saved by 1.5.0 (in the last scan) have no `wantsModelSummary`.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        stack = try values.decodeIfPresent(String.self, forKey: .stack)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        lastCommit = try values.decodeIfPresent(Date.self, forKey: .lastCommit)
        lastCommitSubject = try values.decodeIfPresent(String.self, forKey: .lastCommitSubject)
        commitCount = try values.decodeIfPresent(Int.self, forKey: .commitCount)
        wantsModelSummary = try values.decodeIfPresent(Bool.self, forKey: .wantsModelSummary) ?? false
    }

    /// "Last commit 5 months ago · 57 commits", or nil without git history.
    public func activity(now: Date) -> String? {
        guard let lastCommit else { return nil }
        var text = "Last commit \(lastCommit.formatted(.relative(presentation: .named, unitsStyle: .wide)))"
        if let commitCount { text += commitCount == 1 ? " · 1 commit" : " · \(commitCount) commits" }
        return text
    }

    /// One line without any model: the description if there is one, otherwise the stack and the latest commit.
    public var plainBlurb: String? {
        if let description { return description.count > 140 ? String(description.prefix(137)) + "…" : description }
        let base = stack.map { "\($0) project" }
        guard let subject = lastCommitSubject else { return base }
        return (base.map { "\($0) · " } ?? "") + "last commit: \"\(subject)\""
    }

    /// The facts a language model gets: no dates, so it can't misjudge activity.
    public var prompt: String {
        var lines = ["Project folder name: \(name)"]
        if let stack { lines.append("Technology: \(stack)") }
        if let description { lines.append("Description from the project: \(description)") }
        if let lastCommitSubject { lines.append("Latest commit message: \(lastCommitSubject)") }
        return lines.joined(separator: "\n")
    }
}
