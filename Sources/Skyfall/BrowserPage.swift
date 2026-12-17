import UniformTypeIdentifiers
import WebKit

@MainActor protocol BrowserSurface: AnyObject {
    var latest: BrowserPage.Frame? { get }
    var failed: ((String) -> Void)? { get set }
    var closed: (() -> Void)? { get set }
    func open()
    func close()
    func show()
    func fresh(after time: ContinuousClock.Instant) async throws -> BrowserPage.Frame
    func apply(_ plan: BrowserPlan, to target: BrowserPage.Frame) async throws -> String
    func scroll(up: Bool, target: BrowserPage.Frame) async throws -> String
}

/// A private WebKit window. No connection to other tabs, the desktop or the system clipboard.
@MainActor final class BrowserPage: NSObject, BrowserSurface, WKNavigationDelegate, NSWindowDelegate {
    static let paint = URL(string: "https://jspaint.app/")!
    static let wiki = URL(string: "https://en.wikipedia.org/wiki/Main_Page")!
    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil, url.query == nil
        else { return false }
        switch url.host {
        case paint.host:
            return url.path == "/"
                && (url.fragment == nil || url.fragment?.wholeMatch(of: #/local:[a-zA-Z0-9_-]+/#) != nil)
        case wiki.host:
            return url.path.hasPrefix("/wiki/") && !url.path.contains(":")
        default: return false
        }
    }

    struct Link: Decodable, Equatable {
        let href: String
        let text: String
        let x, y, width, height: Double
    }

    struct Frame {
        let png: Data
        let revision: Int
        let url: URL
        let time: ContinuousClock.Instant
        var canvas: String?
        var links: [Link] = []

        func link(_ x: Int, _ y: Int) -> Link? {
            let hits = links.filter { link in
                CGRect(x: link.x, y: link.y, width: link.width, height: link.height).contains(
                    CGPoint(x: x, y: y))
            }
            return hits.count == 1 ? hits.first : nil
        }

        func matches(_ other: Frame, for plan: BrowserPlan) -> Bool {
            guard url == other.url, revision == other.revision else { return false }
            if case .draw = plan {
                return canvas != nil && canvas == other.canvas
            }
            if case .link(let x, let y) = plan {
                guard let pinned = link(x, y) else { return false }
                return pinned == other.link(x, y)
            }
            return canvas != nil ? canvas == other.canvas : png == other.png
        }
    }
    private final class Window: NSWindow {
        var revision = 0
        override func sendEvent(_ event: NSEvent) {
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown, .leftMouseDragged: revision += 1
            default: break
            }
            super.sendEvent(event)
        }
    }
    private let window = Window(
        contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let web: WKWebView
    private let origin: URL
    private var sampler: Task<Void, Never>?
    private var frame: Frame?
    static let recovery =
        "Paint may have a floating selection. Click the grey area outside the canvas to commit it or use Edit → Undo before saving."
    private(set) var pendingPaste = false
    private(set) var samples = 0
    private(set) var captureDuration = Duration.zero
    var failed: ((String) -> Void)?
    var closed: (() -> Void)?
    var latest: Frame? {
        guard let frame, valid(frame), frame.time.duration(to: .now) < .seconds(2) else { return nil }
        return frame
    }
    private func valid(_ frame: Frame) -> Bool {
        sampler != nil && window.isVisible && !web.isLoading && window.revision == frame.revision
            && web.url == frame.url
    }

    init(reading: Bool) {
        origin = reading ? Self.wiki : Self.paint
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = WKWebView(frame: window.contentView!.bounds, configuration: config)
        super.init()
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 520)
        window.delegate = self
        web.navigationDelegate = self
        window.contentView = web
        window.title = "Skyfall · " + (origin.host ?? "") + " · Live browser"
        window.center()
        if let screen = window.screen?.visibleFrame {
            window.setFrameTopLeftPoint(NSPoint(x: screen.minX + 12, y: screen.maxY - 45))
        }
    }

    func show() { window.makeKeyAndOrderFront(nil) }
    func open() {
        window.makeKeyAndOrderFront(nil)
        web.load(URLRequest(url: origin))
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    func canvasPNG() async throws -> Data {
        guard !pendingPaste,
            try await web.callAsyncJavaScript(
                "return !document.querySelector('.selection,.textbox')", arguments: [:], in: nil,
                contentWorld: .defaultClient) as? Bool == true
        else { throw Failure(Self.recovery) }
        guard origin == Self.paint, let target = latest,
            let image = try await web.callAsyncJavaScript(
                "return document.querySelector('.canvas-area > canvas')?.toDataURL()", arguments: [:],
                in: nil,
                contentWorld: .defaultClient) as? String, image.hasPrefix("data:image/png;base64,"),
            let bytes = Data(base64Encoded: String(image.dropFirst(22))), valid(target)
        else { throw Failure("Can’t read this canvas.") }
        return bytes
    }

    func exportCanvas() async throws {
        guard let target = latest else { return }
        let bytes = try await canvasPNG()
        guard valid(target) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Drawing.png"
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url, valid(target) else {
            return
        }
        try bytes.write(to: url, options: .atomic)
    }

    func windowDidResize(_ notification: Notification) { window.revision += 1 }
    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        closed?()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed?("Browser stopped responding.") }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        if (error as NSError).code != NSURLErrorCancelled {
            failed?("Couldn’t load the site. Check your connection.")
        }
    }
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.targetFrame?.isMainFrame == true, !navigationAction.shouldPerformDownload,
            navigationAction.request.httpMethod == "GET", let url = navigationAction.request.url,
            Self.allowed(url), url.host == origin.host
        else {
            decisionHandler(.cancel)
            return
        }
        window.revision += 1
        decisionHandler(.allow)
    }
    func close() {
        sampler?.cancel()
        sampler = nil
        frame = nil
        closed = nil
        failed = nil
        web.stopLoading()
        if window.delegate != nil { window.close() }
    }

    private func sample() async {
        guard window.isVisible, !web.isLoading, let url = web.url, url.host == origin.host, Self.allowed(url)
        else { return }
        let revision = window.revision
        let start = ContinuousClock.now
        var canvas: String?
        var links = [Link]()
        if origin == Self.paint {
            // Fonts and seasonal decorations can animate outside the editor. Bind the
            // actual drawing surface independently of the full viewport sent for vision.
            guard
                let value = try? await web.callAsyncJavaScript(
                    """
                    const c = document.querySelector('.canvas-area > canvas');
                    if (!c || !c.width || !c.height || c.width > 2048 || c.height > 2048) return null;
                    return c.toDataURL();
                    """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String
            else { return }
            canvas = value
        } else if let json = try? await web.callAsyncJavaScript(
            """
            const boxes = [];
            for (const link of document.querySelectorAll('a[href]')) {
                if (link.origin !== location.origin || !link.pathname.startsWith('/wiki/')) continue;
                for (const r of link.getClientRects()) {
                    if (r.bottom<=0 || r.right<=0 || r.top>=innerHeight || r.left>=innerWidth) continue;
                    boxes.push({href:link.href, text:link.innerText.slice(0,128),
                        x:r.left*1000/innerWidth, y:r.top*1000/innerHeight,
                        width:r.width*1000/innerWidth, height:r.height*1000/innerHeight});
                    if (boxes.length >= 512) break;
                }
                if (boxes.length >= 512) break;
            }
            return JSON.stringify(boxes);
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? String, json.utf8.count <= 262144
        {
            links = (try? JSONDecoder().decode([Link].self, from: Data(json.utf8))) ?? []
        }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: min(640, web.bounds.width))
        guard !Task.isCancelled, let image = try? await web.takeSnapshot(configuration: config),
            let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        else { return }
        let next = Frame(png: png, revision: revision, url: url, time: start, canvas: canvas, links: links)
        guard valid(next) else { return }
        captureDuration = start.duration(to: .now)
        samples += 1
        frame = next
    }

    func fresh(after time: ContinuousClock.Instant) async throws -> Frame {
        let until = ContinuousClock.now.advanced(by: .seconds(12))
        while sampler != nil, ContinuousClock.now < until {
            try Task.checkCancellation()
            if let latest, latest.time > time { return latest }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw Failure("No fresh browser view. Check the page.")
    }

    func apply(_ plan: BrowserPlan, to target: Frame) async throws -> String {
        try Task.checkCancellation()
        guard valid(target), let current = latest, target.matches(current, for: plan) else {
            throw Failure("The browser changed. Ask again.")
        }
        switch plan {
        case .answer(let text): return text
        case .draw(let shapes):
            guard origin == Self.paint, let baseline = target.canvas else {
                throw Failure("Open the Paint browser to draw.")
            }
            guard !pendingPaste else { throw Failure(Self.recovery) }
            pendingPaste = true
            defer { pendingPaste = false }
            let result = try await web.callAsyncJavaScript(
                Self.draw, arguments: ["shapes": shapes, "baseline": baseline],
                in: nil, contentWorld: .defaultClient)
            if let expected = result as? String {
                for _ in 0..<50 {
                    try await Task.sleep(for: .milliseconds(40))
                    guard valid(target), !Task.isCancelled else { throw CancellationError() }
                    if let actual = try await web.callAsyncJavaScript(
                        Self.commitSelection, arguments: [:], in: nil,
                        contentWorld: .defaultClient) as? String
                    {
                        window.revision += 1
                        if actual == expected { return "Drawing verified in JS Paint." }
                        break
                    }
                }
            }
            throw Failure(Self.recovery)
        case .link(let x, let y):
            guard origin == Self.wiki,
                let href = try await web.callAsyncJavaScript(
                    "return document.elementFromPoint(innerWidth*x/1000, innerHeight*y/1000)?.closest('a')?.href || ''",
                    arguments: ["x": x, "y": y], in: nil, contentWorld: .defaultClient) as? String,
                href == target.link(x, y)?.href, let url = URL(string: href), Self.allowed(url),
                url.host == origin.host, url != target.url,
                valid(target), !Task.isCancelled
            else { throw Failure("No article link there.") }
            web.load(URLRequest(url: url))
            let next = try await fresh(after: .now)
            guard next.url == url else { throw Failure("Couldn’t verify the destination.") }
            return "Opened " + url.lastPathComponent.replacingOccurrences(of: "_", with: " ")
        }
    }

    func scroll(up: Bool, target: Frame) async throws -> String {
        guard origin == Self.wiki, valid(target), !Task.isCancelled else {
            throw Failure("Scroll in the reading window.")
        }
        let moved = try await web.callAsyncJavaScript(
            "const y=scrollY; scrollBy({top:innerHeight*delta,behavior:'instant'}); return (scrollY-y)*delta>0",
            arguments: ["delta": up ? -0.8 : 0.8], in: nil, contentWorld: .defaultClient)
        guard moved as? Bool == true else { throw Failure("The page didn’t move.") }
        window.revision += 1
        return up ? "Scrolled up." : "Scrolled down."
    }

    // Import one composited PNG through the editor's Paste event. Verify that Paint
    // actually committed the new pixels, independently of the model's answer.
    private static let draw = """
        const canvas = document.querySelector('.canvas-area > canvas');
        if (!canvas || location.hostname !== 'jspaint.app' || canvas.width > 2048 || canvas.height > 2048 ||
            document.querySelector('.selection,.textbox,.dialog-window')) return false;
        const area = canvas.parentElement;
        if (area.scrollLeft || area.scrollTop) return false;
        const image = document.createElement('canvas');
        image.width = canvas.width; image.height = canvas.height;
        const ctx = image.getContext('2d');
        ctx.drawImage(canvas,0,0);
        const before = image.toDataURL();
        if (before !== baseline) return false;
        const scale = Math.min(image.width/640,image.height/360);
        ctx.translate((image.width-scale*640)/2,(image.height-scale*360)/2);
        ctx.scale(scale,scale);
        ctx.lineCap = ctx.lineJoin = 'round';
        for (const [fill,stroke,width,...args] of shapes) {
            const path = args.length === 1 ? new Path2D(args[0]) : new Path2D();
            if (args.length === 4) path.ellipse(...args,0,0,Math.PI*2);
            if (fill !== 'none') {ctx.fillStyle=fill;ctx.fill(path)}
            if (stroke !== 'none' && width) {ctx.lineWidth=width;ctx.strokeStyle=stroke;ctx.stroke(path)}
        }
        const expected = image.toDataURL();
        if (expected === before || canvas.toDataURL() !== before) return false;
        const bytes = Uint8Array.from(atob(expected.split(',')[1]), c => c.charCodeAt(0));
        const data = new DataTransfer();
        data.items.add(new File([bytes],'drawing.png',{type:'image/png'}));
        window.dispatchEvent(new ClipboardEvent('paste',{clipboardData:data,bubbles:true,cancelable:true}));
        return expected;
        """
    private static let commitSelection = """
        if (!document.querySelector('.selection')) return null;
        window.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));
        return document.querySelector('.canvas-area > canvas')?.toDataURL();
        """
}
