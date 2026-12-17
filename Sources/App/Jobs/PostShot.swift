import AppKit
import Jobs
import WebKit

extension PostCamera {
    /// Real pictures of posts and pages, taken by the app itself. Nothing shows on the screen, nothing plays, and no account, cookie or history is used or kept.
    static func web() -> PostCamera { PostCamera { try await PostShot.take($0) } }
}

/// One page, opened in a web view that is in no window.
@MainActor
final class PostShot: NSObject, WKNavigationDelegate {
    /// Posts are small on their own pages. This makes them sharp also when they are shown large.
    private static let zoom = 4.0

    private var status = 200
    private var done: ((String?) -> Void)?

    static func take(_ link: PostLink) async throws -> PostCamera.Picture { try await PostShot().take(link) }

    /// Where the post is on its page, once it is really there. `gone`: the page says there is no such post.
    private static func script(_ link: PostLink) -> String {
        let find = switch link {
        case .x: "document.querySelector('article')"
        case .linkedin: "document.querySelector('article')"
        case .tiktok: "document.querySelector('[data-e2e=\"Player-Layer-LayerContent\"], main, #app > div, body > div')"
        case .page: "document.documentElement"
        }
        return """
        (() => {
          const text = document.body ? document.body.innerText : '', e = \(find);
          const gone = /Page not found|Video currently unavailable|Couldn.t find this|post (is|was) (unavailable|deleted)|doesn.t exist/i.test(text.slice(0, 600));
          const wall = !!document.querySelector('input[type=password]') || /^\\s*(log in|sign in|join linkedin)/i.test(text);
          if (!e) return JSON.stringify({ready: false, gone, wall, waiting: 0});
          const r = e.getBoundingClientRect();
          const waiting = [...e.querySelectorAll('img')].filter(i => { const b = i.getBoundingClientRect(); return b.width > 1 && !(i.complete && i.naturalWidth > 1); }).length;
          return JSON.stringify({ready: r.width > 80 && r.height > 60 && (e.innerText || '').trim().length > 0, gone, wall, waiting, x: r.x, y: r.y, w: r.width, h: r.height});
        })()
        """
    }

    private struct Seen: Decodable { var ready: Bool, gone: Bool, wall: Bool, waiting: Int, x: Double?, y: Double?, w: Double?, h: Double? }

    private func take(_ link: PostLink) async throws -> PostCamera.Picture {
        let page: Bool = if case .page = link { true } else { false }
        let zoom = page ? 2 : Self.zoom, size = page ? CGSize(width: 1280, height: 900) : link.site == "TikTok" ? CGSize(width: 340, height: 760) : CGSize(width: 550, height: 1400)
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.mediaTypesRequiringUserActionForPlayback = .all
        setup.preferences.javaScriptCanOpenWindowsAutomatically = false
        guard let walls = await Self.walls() else { throw JobTrouble("The page couldn't be opened safely.") }
        setup.userContentController.add(walls)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: size.width * zoom, height: size.height * zoom), configuration: setup)
        web.setValue(page, forKey: "drawsBackground")
        web.pageZoom = zoom
        web.navigationDelegate = self
        defer {
            web.navigationDelegate = nil
            web.stopLoading()
        }
        let wrong: String? = await withCheckedContinuation { k in
            done = { [weak self] why in
                self?.done = nil
                k.resume(returning: why)
            }
            web.load(URLRequest(url: link.address, timeoutInterval: 20))
            // A page can go on loading forever. What is there by then is looked at.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.done?(nil)
            }
        }
        if let wrong { throw JobTrouble("\(link.site) couldn't be opened. \(wrong)") }
        guard status < 400 else { throw JobTrouble(status == 404 || status == 410 ? "\(link.site) has no such page." : "\(link.site) didn't let it be opened (\(status)).") }

        // Larger faces than the small ones the page asks for.
        if case .x = link {
            _ = await Self.run(web, "setInterval(() => document.querySelectorAll('img').forEach(i => { if (i.src.includes('_normal.')) i.src = i.src.replace('_normal.', '_400x400.') }), 200); 1")
        }
        // LinkedIn waits with its pictures until someone scrolls to them, and a face only fades in on a page that is in a window.
        if case .linkedin = link {
            _ = await Self.run(web, """
            setInterval(() => {
              document.querySelectorAll('img[data-delayed-url]').forEach(i => { if (i.src !== i.dataset.delayedUrl) i.src = i.dataset.delayedUrl });
              document.querySelectorAll('article div[role=img]').forEach(e => {
                e.style.setProperty('transition', 'none', 'important');
                e.style.setProperty('opacity', '1', 'important');
                const from = e.dataset.delayedUrl || (getComputedStyle(e).backgroundImage.match(/url\\("(.*)"\\)/) || [])[1];
                if (!from || e.querySelector('img')) return;
                const i = document.createElement('img');
                i.src = from;
                i.style.cssText = 'position:absolute;inset:0;width:100%;height:100%;object-fit:cover;border-radius:inherit';
                e.appendChild(i);
              });
            }, 300); 1
            """)
        }
        var seen: Seen?, calm = 0
        let until = Date().addingTimeInterval(16)
        while Date() < until {
            try await Task.sleep(for: .milliseconds(400))
            guard let text = await Self.run(web, Self.script(link)), let now = try? JSONDecoder().decode(Seen.self, from: Data(text.utf8)) else { continue }
            let same = now.ready && now.waiting == 0 && now.w == seen?.w && now.h == seen?.h
            seen = now
            calm = same ? calm + 1 : 0
            if calm >= 5 || (now.gone && calm == 0 && !now.ready) { break }
        }
        guard let seen, seen.ready, !seen.gone, let x = seen.x, let y = seen.y, let w = seen.w, let h = seen.h else {
            if seen?.wall == true { throw JobTrouble("\(link.site) wants a login to show it.") }
            throw JobTrouble(page ? "Nothing showed on that page." : "\(link.site) says that post isn't there, or it isn't public.")
        }
        if seen.wall { throw JobTrouble("\(link.site) wants a login to show it.") }
        let whole = CGRect(origin: .zero, size: web.frame.size), part = page ? whole : CGRect(x: x * zoom, y: y * zoom, width: w * zoom, height: h * zoom).integral.intersection(whole)
        guard part.width > 200, part.height > 100 else { throw JobTrouble("Nothing showed on that page.") }
        let shot = WKSnapshotConfiguration()
        shot.rect = part
        let image: CGImage? = await Self.within(15) { end in
            web.takeSnapshot(with: shot) { image, _ in end(image.flatMap { i in i.representations.lazy.compactMap { ($0 as? NSBitmapImageRep)?.cgImage }.first ?? i.cgImage(forProposedRect: nil, context: nil, hints: nil) }) }
        }
        guard let image else { throw JobTrouble("The picture of \(link.site) couldn't be taken.") }
        let trim = link.site == "TikTok"
        // Slow for a large one, so never where the window is drawn.
        let made = await Task.detached(priority: .userInitiated) { () -> PostCamera.Picture? in
            let all = NSBitmapImageRep(cgImage: image)
            guard let bitmap = trim ? Self.trimmed(all) : all, !Self.isBlank(bitmap), let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
            return .init(png: png, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        }.value
        guard let made else { throw JobTrouble("The picture of \(link.site) came out empty.") }
        return made
    }

    /// What `start` gives, or nil after some seconds. A page can keep its own script busy forever, and then it never answers.
    static func within<T>(_ seconds: Double, _ start: (@escaping @MainActor (T?) -> Void) -> Void) async -> T? {
        await withCheckedContinuation { k in
            var waits = true
            let end: @MainActor (T?) -> Void = { got in
                guard waits else { return }
                waits = false
                k.resume(returning: got)
            }
            start(end)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                end(nil)
            }
        }
    }

    private static func run(_ web: WKWebView, _ script: String) async -> String? {
        await within(4) { end in web.evaluateJavaScript(script) { got, _ in end(got as? String) } }
    }

    /// Nothing on a page, not a picture nor a script, comes from this Mac or its network by its address.
    private static func walls() async -> WKContentRuleList? {
        let hosts = ["localhost[:/]", "127\\.", "10\\.", "0\\.", "192\\.168\\.", "169\\.254\\.", "172\\.1[6-9]\\.", "172\\.2[0-9]\\.", "172\\.3[01]\\.", "\\[", "[^/]*\\.local[:/]"]
        let rules = hosts.map { ["trigger": ["url-filter": "^[a-z]+://" + $0], "action": ["type": "block"]] }
        guard let json = try? JSONSerialization.data(withJSONObject: rules) else { return nil }
        return try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "posts", encodedContentRuleList: String(decoding: json, as: UTF8.self))
    }

    /// Without the empty white below and beside it.
    nonisolated static func trimmed(_ b: NSBitmapImageRep) -> NSBitmapImageRep? {
        let w = b.pixelsWide, h = b.pixelsHigh
        func empty(_ x: Int, _ y: Int) -> Bool { b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB).map { $0.alphaComponent < 0.05 || min($0.redComponent, $0.greenComponent, $0.blueComponent) > 0.985 } ?? true }
        func row(_ y: Int) -> Bool { stride(from: 0, to: w, by: 6).allSatisfy { empty($0, y) } }
        func column(_ x: Int) -> Bool { stride(from: 0, to: h, by: 6).allSatisfy { empty(x, $0) } }
        guard let top = (0..<h).first(where: { !row($0) }), let bottom = (0..<h).last(where: { !row($0) }), let left = (0..<w).first(where: { !column($0) }), let right = (0..<w).last(where: { !column($0) }) else { return nil }
        return b.cgImage?.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)).map { NSBitmapImageRep(cgImage: $0) }
    }

    /// One flat color is no picture of anything.
    nonisolated static func isBlank(_ b: NSBitmapImageRep) -> Bool {
        guard b.pixelsWide > 20, b.pixelsHigh > 20 else { return true }
        var seen = Set<[Int]>()
        for i in 1..<40 { for j in 1..<40 {
            guard let c = b.colorAt(x: b.pixelsWide * i / 40, y: b.pixelsHigh * j / 40)?.usingColorSpace(.sRGB) else { continue }
            seen.insert([c.redComponent, c.greenComponent, c.blueComponent].map { Int($0 * 16) })
            if seen.count > 2 { return false }
        } }
        return true
    }

    // MARK: Where it may go

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        // A frame inside may be about:blank or the page's own data.
        guard ["http", "https"].contains(url.scheme ?? "") else { return action.targetFrame?.isMainFrame == false && url.scheme != "file" ? .allow : .cancel }
        guard let host = url.host, !PostLink.isPrivate(host) else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse { status = http.statusCode }
        return response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done?(error.localizedDescription) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { done?(error.localizedDescription) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { done?("It stopped.") }
}
