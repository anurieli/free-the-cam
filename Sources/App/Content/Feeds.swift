import AppKit
import Combine
import Ideas

// What Home, Ideas, Skills and Styles need from the jobs and the library. They know nothing else about either.
// Without one, everything that would need it isn't shown: no empty boxes and no button that does nothing.

/// The jobs there are.
@MainActor protocol JobsFeed: AnyObject {
    /// Sends when anything below is different.
    var changed: AnyPublisher<Void, Never> { get }
    /// Running now, or waiting for an answer. Oldest first.
    var working: [HomeJob] { get }
    /// Finished, and not looked at yet. Newest first.
    var toReview: [HomeResult] { get }
    /// The last jobs that used a skill, newest first. Only what really ran.
    func last(skill: String) -> [PastJob]
    func stop(_ id: String)
    func open(_ id: String)
}

/// Starts jobs.
@MainActor protocol JobStarter: AnyObject {
    /// false: it didn't start, and has said why.
    @discardableResult func start(_ ask: JobAsk) -> Bool
}

/// Where footage is.
@MainActor protocol LibraryFeed: AnyObject {
    var changed: AnyPublisher<Void, Never> { get }
    /// What came in last, newest first, and since when.
    var newest: [LibraryClip] { get }
    var since: Date? { get }
    /// nil: it isn't in the library any more.
    func clip(_ id: String) -> LibraryClip?
    func open(_ id: String)
}

/// What the person asks Claude to do.
struct JobAsk: Equatable {
    var sentence: String
    /// nil: Claude picks.
    var skill: Skill?
    var idea: Idea?
    var style: Style?
}

struct HomeJob: Identifiable, Equatable {
    var id: String
    var title: String
    /// What it's doing now, or what it asks.
    var doing: String?
    /// 0 to 1, if it says.
    var progress: Double?
    var started: Date
    var needsYou = false
}

struct HomeResult: Identifiable, Equatable {
    var id: String
    var title: String
    /// What was done, in a sentence.
    var note: String?
    var version: Int?
    var seconds: Double?
    var picture: NSImage?
}

struct PastJob: Identifiable, Equatable {
    var id: String
    var title: String
    var date: Date
}

struct LibraryClip: Identifiable, Equatable {
    var id: String
    var title: String
    var seconds: Double?
    var picture: NSImage?
}
