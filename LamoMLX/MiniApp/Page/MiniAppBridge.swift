import Foundation

/// An error of the page's own scripts.
nonisolated struct MiniAppPageError: Hashable, Sendable, CustomStringConvertible {
    let text: String
    /// The file it comes from; nil for a script inside the page.
    let path: String?
    let line: Int?
    /// The line of code itself.
    let source: String?

    var description: String {
        guard let path, let line else { return text }
        return "\(text) (\(path):\(line))"
    }
}

/// A key a page listens to. A phone has no keyboard, so the app offers these
/// as buttons under the page.
nonisolated enum MiniAppKey: String, CaseIterable, Sendable {
    case left, up, down, right, space

    /// `key`, `code` and `keyCode` of a DOM keyboard event.
    var event: (key: String, code: String, number: Int) {
        switch self {
        case .left: ("ArrowLeft", "ArrowLeft", 37)
        case .up: ("ArrowUp", "ArrowUp", 38)
        case .right: ("ArrowRight", "ArrowRight", 39)
        case .down: ("ArrowDown", "ArrowDown", 40)
        case .space: (" ", "Space", 32)
        }
    }
}

/// Something the page tells the app.
nonisolated enum MiniAppPageMessage {
    case error(MiniAppPageError)
    /// `localStorage` changed; nil is a removed value.
    case store(key: String, value: String?)
    case clearStore
    case haptic
    /// The page is played with these keys and offers no buttons for them.
    case keys([MiniAppKey])
    /// A clock is running: the phone should not lock itself.
    case ticking(Bool)
}

/// The link between a page and the app. A page uses only what browsers have:
/// `localStorage`, `navigator.vibrate`, keyboard events. The model knows these
/// already, and the page works the same after it is shared as a file.
enum MiniAppBridge {
    static let handler = "lamo"
    /// Gives the page an origin of its own. Without one WebKit hides the text
    /// of every script error and refuses `localStorage`. The name is reserved
    /// and never resolves; a custom scheme does not finish loading at all.
    static let baseURL = URL(string: "https://mini-app.invalid/")!

    /// Whether the address is the page itself and not somewhere else.
    static func isPage(_ url: URL) -> Bool {
        url.scheme == "about"
            || (url.scheme == baseURL.scheme && url.host() == baseURL.host() && url.path() == "/")
    }

    // MARK: - Messages

    static func message(from body: Any, page: String) -> MiniAppPageMessage? {
        guard let body = body as? [String: Any], let kind = body["kind"] as? String else {
            return nil
        }
        switch kind {
        case "error":
            guard let text = body["text"] as? String else { return nil }
            let line = body["line"] as? Int ?? 0
            let file = MiniAppDocument.source(ofLine: line, in: page)
            let lines = page.components(separatedBy: "\n")
            return .error(
                MiniAppPageError(
                    text: text, path: file?.path, line: file?.line,
                    source: lines.indices.contains(line - 1) ? lines[line - 1] : nil))
        case "store":
            guard let key = body["key"] as? String else { return nil }
            return .store(key: key, value: body["value"] as? String)
        case "clear": return .clearStore
        case "haptic": return .haptic
        case "keys":
            let names = body["keys"] as? [String] ?? []
            return .keys(MiniAppKey.allCases.filter { names.contains($0.rawValue) })
        case "ticking": return .ticking(body["on"] as? Bool ?? false)
        default: return nil
        }
    }

    // MARK: - Scripts

    /// Puts the values the app has kept back into `localStorage`. Runs first.
    static func seed(_ values: [String: String]) -> String {
        guard !values.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: values),
            let json = String(data: data, encoding: .utf8)
        else { return "try { localStorage.clear(); } catch {}" }
        return """
            try {
              localStorage.clear();
              for (const [key, value] of Object.entries(\(json))) localStorage.setItem(key, value);
            } catch {}
            """
    }

    /// Sends a key of the on-screen pad to the page.
    static func press(_ key: MiniAppKey, isDown: Bool) -> String {
        let event = key.event
        return """
            (() => {
              const event = new KeyboardEvent('\(isDown ? "keydown" : "keyup")', {
                key: '\(event.key)', code: '\(event.code)', bubbles: true, cancelable: true
              });
              for (const name of ['keyCode', 'which']) {
                Object.defineProperty(event, name, { get: () => \(event.number) });
              }
              (document.activeElement || document.body || document).dispatchEvent(event);
            })();
            """
    }

    /// Runs before the page.
    static let script = """
        (() => {
          const send = (kind, body = {}) =>
            window.webkit.messageHandlers.\(handler).postMessage({ kind, ...body });

          // What a browser refuses without a real touch is not a mistake.
          const refusals = ['NotAllowedError', 'AbortError'];
          const report = (text, line) =>
            send('error', { text: String(text).slice(0, 300), line: line || 0 });
          window.addEventListener('error', (event) => {
            if (event.message) report(event.message, event.lineno);
          });
          window.addEventListener('unhandledrejection', (event) => {
            const reason = event.reason;
            if (reason && refusals.includes(reason.name)) return;
            report((reason && reason.message) || reason, reason && reason.line);
          });

          // Every change of localStorage also reaches the app, which keeps it.
          try {
            const real = window.localStorage;
            const tell = (key) => send('store', { key: String(key), value: real.getItem(key) });
            const methods = {
              setItem(key, value) { real.setItem(key, value); tell(key); },
              removeItem(key) { real.removeItem(key); tell(key); },
              clear() { real.clear(); send('clear'); }
            };
            const storage = new Proxy(real, {
              get(target, name) {
                if (Object.hasOwn(methods, name)) return methods[name];
                const value = Reflect.get(target, name);
                return typeof value === 'function' ? value.bind(target) : value;
              },
              set(target, name, value) { target[name] = value; tell(name); return true; },
              deleteProperty(target, name) { delete target[name]; tell(name); return true; }
            });
            Object.defineProperty(window, 'localStorage', {
              configurable: true, enumerable: true, get: () => storage
            });
          } catch {}

          navigator.vibrate = () => { send('haptic'); return true; };

          // A countdown must not stop because the phone has locked itself.
          const clocks = new Set();
          let isTicking = false;
          const tick = () => {
            if (isTicking === clocks.size > 0) return;
            isTicking = clocks.size > 0;
            send('ticking', { on: isTicking });
          };
          const startInterval = window.setInterval;
          const stopInterval = window.clearInterval;
          window.setInterval = (action, delay, ...rest) => {
            const id = startInterval.call(window, action, delay, ...rest);
            if (delay >= 100 && delay <= 1000) { clocks.add(id); tick(); }
            return id;
          };
          window.clearInterval = window.clearTimeout = (id) => {
            stopInterval.call(window, id);
            if (clocks.delete(id)) tick();
          };

          // Keys the page is played with, unless it can already be played by touch.
          const names = {
            left: /ArrowLeft|\\bKeyA\\b|\\b37\\b/, up: /ArrowUp|\\bKeyW\\b|\\b38\\b/,
            right: /ArrowRight|\\bKeyD\\b|\\b39\\b/, down: /ArrowDown|\\bKeyS\\b|\\b40\\b/,
            space: /['"`] ['"`]|\\bSpace\\b|\\b32\\b/
          };
          const arrow = /^[^\\p{L}\\d]{1,3}$|^(вверх|вниз|влево|вправо|up|down|left|right)$/iu;
          window.addEventListener('load', () => setTimeout(() => {
            const code = [...document.scripts].map((script) => script.textContent).join('\\n')
              + [...document.querySelectorAll('[onkeydown], [onkeyup]')]
                .map((node) => node.getAttribute('onkeydown') || node.getAttribute('onkeyup')).join('\\n');
            if (!/keydown|keyup|keypress/.test(code)) return;
            if (/touchstart|touchmove|pointerdown|pointermove/.test(code)) return;
            const buttons = [...document.querySelectorAll('button, [onclick]')];
            if (buttons.filter((node) => arrow.test(node.textContent.trim())).length >= 2) return;
            const keys = Object.keys(names).filter((name) => names[name].test(code));
            if (keys.some((name) => name !== 'space')) send('keys', { keys });
          }, 0));
        })();
        """
}
