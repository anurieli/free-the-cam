@testable import Agents
import Document
@testable import Ideas
@testable import Interop
@testable import Jobs
@testable import Recorder
import XCTest

/// Home's box: what is a question and what is a job, what a quick answer may use, and what Claude is given to work with.
@MainActor final class QuickAskTests: XCTestCase {
    private let fm = FileManager.default
    private var base = URL(fileURLWithPath: "/"), root = URL(fileURLWithPath: "/"), defaults = UserDefaults.standard, suite = ""

    override func setUpWithError() throws {
        base = fm.temporaryDirectory.appendingPathComponent("quick-" + UUID().uuidString).resolvingSymlinksInPath()
        root = base.appendingPathComponent("recordings")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "quick-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: base)
    }

    private func until(_ what: String, _ seconds: Double = 25, _ done: () -> Bool) async throws {
        let end = Date() + seconds
        while Date() < end { if done() { return }; try await Task.sleep(for: .milliseconds(30)) }
        XCTFail("never: \(what)")
    }

    // MARK: A question or a job

    func testWhatIsAQuestion() {
        for q in ["What have I not used yet?", "what did I film in Lisbon", "Which take is the longest", "Where do I talk about coffee", "How many clips have rain in them", "Find every clip where I talk about coffee",
                  "List my ideas", "Show me the desk shots", "do I have a clip of a train", "Have I used the street clip", "Any clips of rain?", "Please find the beach", "What\u{2019}s new?", "What should I make next?", "Is there a take I could cut?"] {
            XCTAssertTrue(Home.isQuestion(q), q)
        }
        for j in ["Make a short from this morning's take", "Cut the pauses", "Find the best clips and make a short", "Can you make a short from the coffee take?", "How about a short on coffee", "Showreel from my takes", "Whatever you like", "Captions, please", "find", "", "  ",
                  "Could you write a script?", "List the best lines and put them on screen"] {
            XCTAssertFalse(Home.isQuestion(j), j)
        }
    }

    func testOnlyAQuestionWithNothingPickedIsQuick() throws {
        let skill = base.appendingPathComponent("skills/Video/cut")
        try fm.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("---\nname: cut\ndescription: Cuts.\n---\n".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        XCTAssertTrue(JobAsk(sentence: "What is in it?").isQuick)
        XCTAssertFalse(JobAsk(sentence: "What is in it?", skill: KnowHow.skills(in: base.appendingPathComponent("skills")).first).isQuick)
        XCTAssertFalse(JobAsk(sentence: "What is in it?", attached: [.init(kind: .clip("a"), title: "A")]).isQuick)
        XCTAssertFalse(JobAsk(sentence: "Make a short").isQuick)
    }

    private final class Made: QuickAnswerer, AskStarter {
        var answerBlock: JobEngine.Block?, block: JobEngine.Block?, asked: [String] = [], started: [JobAsk] = [], stops = 0
        var heard: ((QuickAsk.Event) -> Void)?
        func ask(_ question: String, _ heard: @escaping @MainActor (QuickAsk.Event) -> Void) { asked.append(question); self.heard = heard }
        func stopAnswer() { stops += 1 }
        func start(_ ask: JobAsk) throws { started.append(ask) }
    }

    func testTheBoxAnswersOrStarts() throws {
        let content = ContentModel(defaults: defaults), made = Made()
        (content.answerer, content.starter) = (made, made)
        // Background work is off, and a question is answered all the same.
        made.block = .off
        XCTAssertTrue(content.send(.init(sentence: "What have I not used yet?")))
        XCTAssertEqual(made.asked, ["What have I not used yet?"])
        XCTAssertNil(content.blocked)
        let first = try XCTUnwrap(made.heard)
        first(.step("Looked at your takes")); first(.step("Looked at your takes"))
        first(.words("Three"))
        first(.words("Three clips."))
        first(.shown([.init(id: "a", start: 4), .init(id: "b")])); first(.shown([.init(id: "a", start: 4, note: "Rain")]))
        XCTAssertEqual(content.answer?.steps, ["Looked at your takes"])
        XCTAssertEqual(content.answer?.words, "Three clips.")
        XCTAssertEqual(content.answer?.shown, [.init(id: "a", start: 4, note: "Rain"), .init(id: "b")])
        first(.end(wrong: nil))
        XCTAssertEqual(content.answer?.isDone, true)

        // As a job it needs the switch. The answer stays until there is one.
        content.makeAnswerAJob()
        XCTAssertEqual(content.blocked, .off)
        XCTAssertNotNil(content.answer)
        made.block = nil
        content.makeAnswerAJob()
        XCTAssertEqual(made.started.map(\.sentence), ["What have I not used yet?"])
        XCTAssertNil(content.answer)
        XCTAssertEqual(made.stops, 0, "it was done already")

        // What the last one still says isn't the new one's answer.
        XCTAssertTrue(content.send(.init(sentence: "Which take is the longest?")))
        first(.words("Old"))
        XCTAssertEqual(content.answer?.words, "")
        content.closeAnswer()
        XCTAssertEqual(made.stops, 1)
        XCTAssertNil(content.answer)

        // With something attached it's a job, also as a question.
        XCTAssertTrue(content.send(.init(sentence: "What is this about?", attached: [.init(kind: .clip("a"), title: "A")])))
        XCTAssertEqual(made.started.count, 2)

        made.answerBlock = .noClaude
        XCTAssertFalse(content.send(.init(sentence: "Where is the beach?")))
        XCTAssertEqual(content.blocked, .noClaude)
        XCTAssertEqual(made.asked.count, 2)
        content.dropBlocked()
        XCTAssertNil(content.blocked)
    }

    // MARK: What it may use

    private func call(_ server: AgentServer, _ name: String, _ given: [String: Any] = [:]) async throws -> (text: String, wrong: Bool) {
        let line = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": name, "arguments": given]] as [String: Any])
        let said = await server.answer(String(decoding: line, as: UTF8.self))
        let r = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(XCTUnwrap(said).utf8)) as? [String: Any])?["result"] as? [String: Any])
        return ((r["content"] as! [[String: Any]])[0]["text"] as! String, r["isError"] as? Bool ?? false)
    }

    func testAQuickAnswerCanOnlyLook() async throws {
        let root = root, shown = Box<[Job.Shown]>([])
        let server = AgentServer(library: { AgentLibrary(root: root) }, folder: base.appendingPathComponent("notes"), mayCut: { true }, mayRecord: { true }, desk: { JobDesk(store: JobStore(root: root), isOn: { true }) }, footage: { _ in [] }, answering: { s in shown.change { $0 += s } })
        let tools = server.tools(.standard)
        XCTAssertEqual(tools.count, QuickAsk.tools.count)
        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), ["list_projects", "list_takes", "get_transcript", "get_notes", "search_footage", "list_ideas", "get_idea", "show_clips"])
        for t in tools { XCTAssertEqual((t["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool, true, "\(t["name"] ?? "")") }
        // Everything else is refused, not only hidden.
        let all = Set((AgentServer.tools(.standard) + IdeaTools.list() + AgentServer.jobTools(inside: false) + AgentServer.jobTools(inside: true)).compactMap { $0["name"] as? String })
        for name in all.subtracting(QuickAsk.tools).union(["a_tool_from_tomorrow"]) {
            let said = try await call(server, name, ["take": "Inbox/REC_1", "sentence": "x", "title": "x"])
            XCTAssertTrue(said.wrong && said.text.contains("only look"), name)
        }
        XCTAssertEqual(JobStore(root: root).all(), [])
        _ = try await call(server, "show_clips", ["clips": [["id": "a", "start": 12.5, "note": "Pouring"], ["id": "Inbox/REC_1", "start": -3]]])
        XCTAssertEqual(shown.value, [.init(id: "a", start: 12.5, note: "Pouring"), .init(id: "Inbox/REC_1")])
        for bad in [[:], ["clips": [[String: Any]]()], ["clips": [["note": "x"]]]] as [[String: Any]] { let said = try await call(server, "show_clips", bad); XCTAssertTrue(said.wrong) }
        // Without a library it isn't offered a search.
        let bare = AgentServer(library: { AgentLibrary(root: root) }, folder: base, mayCut: { true }, answering: { _ in })
        XCTAssertFalse(bare.tools(.standard).contains { $0["name"] as? String == "search_footage" })
    }

    func testHowItIsStarted() throws {
        let a = QuickAsk.arguments(config: URL(fileURLWithPath: "/c.json"), model: "sonnet")
        func after(_ flag: String) throws -> String { a[try XCTUnwrap(a.firstIndex(of: flag)) + 1] }
        XCTAssertEqual(try after("--tools"), "", "no Bash, Read, Write, Edit or web")
        XCTAssertEqual(Set(try after("--allowedTools").split(separator: ",").map(String.init)), Set(QuickAsk.tools.map { "mcp__opencam__" + $0 }))
        XCTAssertEqual(try after("--setting-sources"), "")
        XCTAssertEqual(try after("--permission-mode"), "dontAsk")
        for flag in ["--strict-mcp-config", "--disable-slash-commands", "--no-chrome", "--no-session-persistence"] { XCTAssertTrue(a.contains(flag), flag) }
        XCTAssertFalse(a.joined().contains("dangerously"))
        XCTAssertEqual(QuickAsk.Setup(claude: { nil }, tools: { _ in { _ in nil } }).model, "sonnet")
    }

    // MARK: The whole way, with a made-up Claude in the real walls

    private func quick(_ events: Box<[QuickAsk.Event]>, longest: Double = 60) throws -> (QuickAsk, (String) -> Void) {
        let fake = base.appendingPathComponent("claude"), root = root, notes = base.appendingPathComponent("notes")
        try Data(Self.script.utf8).write(to: fake)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        var setup = QuickAsk.Setup(claude: { fake }, tools: { show in
            let server = AgentServer(library: { AgentLibrary(root: root) }, folder: notes, mayCut: { true }, footage: { _ in [] }, answering: show)
            return { await server.answer($0) }
        })
        setup.longest = longest
        let q = QuickAsk(setup)
        return (q, { text in q.start(text) { e in events.change { $0.append(e) } } })
    }

    private func left() -> [String] { ((try? fm.contentsOfDirectory(atPath: "/private/tmp")) ?? []).filter { $0.hasPrefix("ftc-") && fm.fileExists(atPath: "/private/tmp/\($0)/ask") } }

    private func ended(_ e: [QuickAsk.Event]) -> Bool { if case .end = e.last { true } else { false } }

    func testAnAnswerComesAsItIsWritten() async throws {
        let heard = Box<[QuickAsk.Event]>([]), before = Set(left()), (q, ask) = try quick(heard)
        defer { q.quit() }
        ask("WHERE is the rain?")
        try await until("ends") { ended(heard.value) }
        XCTAssertEqual(heard.value, [.words("Let me look."), .words(""), .step("Searched your footage for \u{201C}rain\u{201D}"), .shown([.init(id: "a", start: 4, note: "Rain")]), .words("One"), .words("One clip."), .words("One clip."), .words("One clip. walls held"), .end(wrong: nil)])
        try await until("cleaned up") { Set(left()).subtracting(before).isEmpty }
    }

    func testWhatGoesWrongIsSaid() async throws {
        let heard = Box<[QuickAsk.Event]>([]), (q, ask) = try quick(heard, longest: 4)
        defer { q.quit() }
        ask("LOGIN")
        try await until("login") { ended(heard.value) }
        guard case let .end(wrong?) = heard.value.last else { return XCTFail("\(heard.value)") }
        XCTAssertTrue(wrong.contains("isn't signed in") && wrong.hasSuffix("Then ask again."), wrong)
        heard.change { $0 = [] }
        ask("SLEEP")
        try await until("too long") { ended(heard.value) }
        guard case let .end(late?) = heard.value.last else { return XCTFail("\(heard.value)") }
        XCTAssertTrue(late.contains("Make it a job"), late)
    }

    func testClosedMeansQuiet() async throws {
        let heard = Box<[QuickAsk.Event]>([]), before = Set(left()), (q, ask) = try quick(heard)
        ask("SLEEP")
        try await until("runs") { heard.value.contains(.words("Let me look.")) }
        q.stop()
        let then = heard.value
        try await until("gone") { Set(left()).subtracting(before).isEmpty }
        XCTAssertEqual(heard.value, then, "nothing is said after it's closed")
        // A new one stops the one before.
        ask("SLEEP")
        ask("WHERE")
        try await until("the second") { ended(heard.value) }
        XCTAssertEqual(heard.value.last, .end(wrong: nil))
        q.quit()
        XCTAssertEqual(Set(left()).subtracting(before), [])
    }

    private static let script = #"""
    #!/usr/bin/perl
    use strict; use JSON::PP; use Socket; use IO::Handle;
    $| = 1;
    my $told = do { local $/; <STDIN> };
    my %a; for my $i (0..$#ARGV) { $a{$ARGV[$i]} = $ARGV[$i+1] // '' }
    sub out { print encode_json($_[0]), "\n" }
    sub part { out({type=>'stream_event', event=>$_[0]}) }
    sub say_ { part({type=>'message_start'}); part({type=>'content_block_delta', delta=>{type=>'text_delta', text=>$_}}) for @_; }
    out({type=>'system', subtype=>'init', session_id=>'S'});
    if ($told =~ /LOGIN/) { out({type=>'result', subtype=>'success', is_error=>JSON::PP::true, total_cost_usd=>0, result=>'Invalid API key · Please run /login'}); exit 1 }
    say_('Let me look.');
    if ($told =~ /SLEEP/) { sleep 120; exit 0 }
    my $c = decode_json(do { open(my $f, '<', $a{'--mcp-config'}) or die; local $/; <$f> });
    my ($nc, @nc) = ($c->{mcpServers}{'opencam'}{command}, @{$c->{mcpServers}{'opencam'}{args}});
    socketpair(my $me, my $it, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die;
    if (!fork) { close $me; open(STDIN, '<&', $it); open(STDOUT, '>&', $it); exec $nc, @nc; exit 1 }
    close $it; $me->autoflush(1);
    my $n = 0;
    sub tool { my ($name, $in) = @_; $n++; print $me encode_json({jsonrpc=>'2.0', id=>$n, method=>'tools/call', params=>{name=>$name, arguments=>$in}}), "\n"; my $l = <$me>; my $r = decode_json($l)->{result}; return ($r->{content}[0]{text}, $r->{isError}) }
    out({type=>'assistant', message=>{content=>[{type=>'tool_use', id=>'1', name=>'mcp__opencam__search_footage', input=>{query=>'rain'}}]}});
    tool('search_footage', {query=>'rain'});
    tool('show_clips', {clips=>[{id=>'a', start=>4, note=>'Rain'}]});
    my ($t, $w) = tool('apply_cuts', {take=>'x', cuts=>[]});
    my $net = system('/usr/bin/curl', '-s', '-m', '5', '-o', '/dev/null', 'https://example.com') != 0;
    my $f; my $read = !open($f, '<', "$ENV{HOME}/.zshrc") && !open($f, '<', "$ENV{HOME}/.claude.json");
    say_('One', ' clip.');
    out({type=>'assistant', message=>{content=>[{type=>'text', text=>'One clip.'}]}});
    out({type=>'result', subtype=>'success', is_error=>JSON::PP::false, duration_ms=>1000, total_cost_usd=>0.01, result=>'One clip. ' . ($w && $net && $read ? 'walls held' : "OPEN $w $net $read")});
    """#

    /// With the Claude Code on this Mac, the person's own sign-in and plan. Only when RECORDER_CLAUDE=real. The takes are made up.
    func testWithTheRealClaudeCode() async throws {
        guard ProcessInfo.processInfo.environment["RECORDER_CLAUDE"] == "real" else { throw XCTSkip("Set RECORDER_CLAUDE=real") }
        let heard = Box<[QuickAsk.Event]>([]), root = root, notes = base.appendingPathComponent("notes"), program = fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/claude")
        let q = QuickAsk(.init(claude: { program }, tools: { show in
            let server = AgentServer(library: { AgentLibrary(root: root) }, folder: notes, mayCut: { false }, footage: { ask in
                ask.words.lowercased().contains("rain") ? [.init(id: "clip-7", title: "Rain on the window", sections: ["B-roll"], tags: ["rain"], length: 14, usedIn: [], moments: [])] : []
            }, answering: show)
            return { await server.answer($0) }
        }))
        defer { q.quit() }
        let from = Date()
        q.start("Which clips of mine have rain in them?") { e in heard.change { $0.append(e) } }
        try await until("ends", 120) { ended(heard.value) }
        print("QUICK", String(format: "%.1f s", Date().timeIntervalSince(from)), heard.value.count, "events")
        for e in heard.value where !{ if case .words = $0 { true } else { false } }(e) { print("QUICK", e) }
        print("QUICK", heard.value.last { if case .words = $0 { true } else { false } } ?? "nothing")
        XCTAssertEqual(heard.value.last, .end(wrong: nil))
        XCTAssertTrue(heard.value.contains { if case let .shown(s) = $0 { s.first?.id == "clip-7" } else { false } })
    }

    // MARK: What a job found

    func testAJobShowsWhatItFound() async throws {
        let project = Package.url("Inbox", in: root), store = JobStore(root: root), root = root
        var j = Job(sentence: "Find rain")
        j.state = .working
        let found = try store.make(j, in: project)
        let server = AgentServer(library: { AgentLibrary(root: root) }, folder: base, mayCut: { true }, desk: { JobDesk(store: store, mine: found.folder, isOn: { true }) }, onlyTakes: [])
        XCTAssertEqual(server.tools(.standard).filter { $0["name"] as? String == "show_clips" }.count, 1)
        _ = try await call(server, "show_clips", ["clips": [["id": "a", "start": 4], ["id": "b"]]])
        let said = try await call(server, "show_clips", ["clips": [["id": "a", "start": 4, "note": "Rain"], ["id": "a", "start": 9]]])
        XCTAssertFalse(said.wrong, said.text)
        let now = try XCTUnwrap(store.find(found.id))
        XCTAssertEqual(now.job.shown, [.init(id: "a", start: 4, note: "Rain"), .init(id: "b"), .init(id: "a", start: 9)])
        XCTAssertEqual(now.job.state, .working)
        XCTAssertTrue(JobStory.text(now).contains("## Found\n\n- a at 4 s: Rain\n- b\n"))
        // Not from outside the app, where nobody would see where it came from.
        let outside = AgentServer(library: { AgentLibrary(root: root) }, folder: base, mayCut: { true }, desk: { JobDesk(store: store, isOn: { true }) })
        XCTAssertFalse(outside.tools(.standard).contains { $0["name"] as? String == "show_clips" })
        let no = try await call(outside, "show_clips", ["clips": [["id": "a"]]])
        XCTAssertTrue(no.wrong)
        // A job from before this has none.
        XCTAssertNil(try JobLog.decoder().decode(Job.self, from: JobLog.encoder().encode(Job(sentence: "x"))).shown)
        let told = JobPrompt.text(Job(sentence: "x"), folder: found.folder, lessons: [], ports: [])
        XCTAssertTrue(told.contains("call show_clips") && told.contains("leave result/ empty"))
    }

    func testStepsInPlainWords() {
        var s = ClaudeStream(folder: URL(fileURLWithPath: "/j"))
        func title(_ tool: String, _ input: [String: Any]) -> String? {
            let line = try! JSONSerialization.data(withJSONObject: ["type": "assistant", "message": ["content": [["type": "tool_use", "id": UUID().uuidString, "name": "mcp__opencam__" + tool, "input": input] as [String: Any]]]] as [String: Any])
            if case let .step(step)? = s.read(line).first { return step.title }
            return nil
        }
        XCTAssertEqual(title("search_footage", ["query": "rain"]), "Searched your footage for \u{201C}rain\u{201D}")
        XCTAssertEqual(title("search_footage", ["section": "B-roll"]), "Looked through B-roll in your footage")
        XCTAssertEqual(title("search_footage", [:]), "Looked through your footage")
        XCTAssertEqual(title("set_layers", ["layers": [1, 2]]), "Laid 2 layers over the take")
        XCTAssertEqual(title("set_layers", ["layers": [Int]()]), "Took its layers off the take")
        XCTAssertEqual(title("make_clip", ["prompt": "x"]), "Asked for a clip made with AI")
        XCTAssertEqual(title("show_clips", ["clips": [["id": "a"]]]), "Showed you 1 clip")
        XCTAssertEqual(title("list_ideas", [:]), "Looked at your ideas")
        XCTAssertEqual(title("get_idea", ["id": "x"]), "Read one of your ideas")
        // No tool a job may use is left with its own name.
        for name in AgentServer.inAJob.keys where !ClaudeStream.own.contains(name) { XCTAssertFalse(title(name, [:])?.hasPrefix("Used ") ?? true, name) }
    }

    // MARK: Attaching

    private func take(_ name: String, _ project: String) throws -> URL {
        let p = Package.url(project, in: root)
        try Package.create(p)
        let movie = p.appendingPathComponent("media/\(name).mov")
        try Data("the recording".utf8).write(to: movie)
        return movie
    }

    func testAJobGetsWhatWasAttached() throws {
        let movie = try take("REC_1", "Course"), notes = base.appendingPathComponent("brief.md")
        try Data("Short".utf8).write(to: notes)
        var here = LibraryClip(id: "a"), out = LibraryClip(id: "b")
        (here.title, here.preview) = ("Beans", URL(fileURLWithPath: "/p/a.mp4"))
        (out.title, out.drive) = ("Beach", "T7")
        let jobs = JobCenter(defaults: defaults, claude: { URL(fileURLWithPath: "/usr/bin/true") }), content = ContentModel(defaults: defaults)
        jobs.use(root, training: .init(root: base.appendingPathComponent("Training")), notes: base.appendingPathComponent("notes"))
        jobs.turn(on: true)
        defer { jobs.quit() }
        let starter = HomeStarter(jobs, take: { _ in nil }, clip: { ["a": here, "b": out][$0] })
        content.starter = starter
        let t = Attachment(kind: .take(movie), title: "One")
        XCTAssertTrue(content.send(.init(sentence: "Make a short", attached: [t, .init(kind: .clip("a"), title: "Beans"), .init(kind: .file(notes), title: "brief.md")])))
        let found = try XCTUnwrap(jobs.all.first), job = found.job
        XCTAssertEqual(found.project.lastPathComponent, "Course.ftc", "it lands in its take's project")
        XCTAssertEqual(job.inputs.map(\.kind), [.take, .clip, .file])
        XCTAssertEqual(job.inputs[0].id, "Course/REC_1", "which is what it may edit")
        XCTAssertEqual(job.inputs.dropFirst().map(\.path), ["/p/a.mp4", notes.path])
        // Said, not left out without a word.
        XCTAssertFalse(content.send(.init(sentence: "Make another", attached: [.init(kind: .clip("b"), title: "Beach")])))
        XCTAssertEqual(content.problem, "Beach is on a drive that isn't plugged in: T7.")
        XCTAssertFalse(content.send(.init(sentence: "Make another", attached: [.init(kind: .file(base.appendingPathComponent("gone")), title: "gone")])))
        XCTAssertEqual(jobs.all.count, 1)
        XCTAssertEqual(try Data(contentsOf: movie), Data("the recording".utf8))
    }

    func testAFileThatIsATakeIsThatTake() throws {
        let movie = try take("REC_1", "Course")
        let item = TakeItem(name: "REC_1", movie: movie, wav: nil, project: "Course", title: "One", date: Date(), length: 3, bytes: 1, width: 1, height: 1, marks: [], cuts: 0, stars: 0)
        XCTAssertEqual(Attachment(file: movie, takes: [item]), .init(kind: .take(movie), title: "One"))
        XCTAssertEqual(Attachment(file: movie, takes: [])?.kind, .file(movie))
        XCTAssertNil(Attachment(file: root, takes: []), "not a whole folder")
        XCTAssertNil(Attachment(file: root.appendingPathComponent("none"), takes: []))
        // A take that Footage lists is still a take.
        XCTAssertEqual(Attachment(HomeClip(id: "x", title: "One", take: movie)).kind, .take(movie))
        XCTAssertEqual(Attachment(HomeClip(id: "x", title: "Beans")).kind, .clip("x"))
        let feed = HomeLibrary(LibraryModel(find: { nil }, old: { [] }), take: { $0 == "Course/REC_1" ? item : nil }) { _, _ in }
        XCTAssertEqual(feed.clip("Course/REC_1")?.take, movie, "Claude can show a take too")
        XCTAssertNil(feed.clip("Course/REC_2"))
    }
}
