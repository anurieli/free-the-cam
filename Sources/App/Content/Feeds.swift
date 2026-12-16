import Combine
import Foundation
import Ideas
import Jobs

// What Home, Ideas, Skills and Styles need from the jobs and the library. They know nothing else about either.
// Without one, everything that would need it isn't shown: no empty boxes and no button that does nothing.

/// The jobs there are.
@MainActor protocol JobsFeed: AnyObject {
    /// Sends when anything below is different.
    var changed: AnyPublisher<Void, Never> { get }
    /// It looked at least once. Until then, nothing here means nothing is known.
    var isRead: Bool { get }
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
@MainActor protocol AskStarter: AnyObject {
    /// Why nothing can start now. nil: it can.
    var block: JobEngine.Block? { get }
    /// Throws why it didn't start, in words for the person.
    func start(_ ask: JobAsk) throws
}

/// Where footage is.
@MainActor protocol LibraryFeed: AnyObject {
    var changed: AnyPublisher<Void, Never> { get }
    var isRead: Bool { get }
    /// What was filmed last, newest first, and since when.
    var newest: [HomeClip] { get }
    var since: Date? { get }
    /// nil: it isn't in the library any more.
    func clip(_ id: String) -> HomeClip?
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
    /// nil: it isn't working now.
    var started: Date?
    var needsYou = false
}

struct HomeResult: Identifiable, Equatable {
    var id: String
    var title: String
    /// What was done, in a sentence.
    var note: String?
    var version: Int?
    var seconds: Double?
    /// A picture or a video.
    var picture: URL?
}

struct PastJob: Identifiable, Equatable {
    var id: String
    var title: String
    var date: Date
}

struct HomeClip: Identifiable, Equatable {
    var id: String
    var title: String
    var seconds: Double?
    /// A picture or a video.
    var picture: URL?
}
