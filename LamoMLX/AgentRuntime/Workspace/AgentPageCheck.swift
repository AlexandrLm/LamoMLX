import Foundation

/// Starts the finished app out of sight and uses it: fills in its fields and
/// presses its buttons. Finds what reading the code cannot: a handler that
/// works with an element that is not there, a button nobody listens to, a
/// script that runs and changes nothing.
enum AgentPageCheck {
    /// Empty when nothing broke, and also when the page did not answer in time:
    /// a check that is not sure must not cost the model another round.
    @concurrent
    nonisolated static func problems(
        in project: MiniAppProject, timeout: Duration = .seconds(5)
    ) async -> [AgentProblem] {
        guard project.isRunnable else { return [] }
        let probe = await MiniAppPageProbe(script: instruments)
        let timer = Task {
            try await Task.sleep(for: timeout)
            await probe.close()
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            let problems = await use(project, in: probe)
            await probe.close()
            return problems
        } onCancel: {
            Task { await probe.close() }
        }
    }

    private struct Press: Decodable {
        let label: String
        /// Something listens to the button.
        let isHandled: Bool
        /// Changes of the page, sounds, timers and dialogs after the press.
        let effects: Int
        /// The page looks different after the press.
        let changes: Bool?
        /// `NaN` or `undefined` that the press brought to the page.
        let garbage: String?
    }

    private static func use(
        _ project: MiniAppProject, in probe: MiniAppPageProbe
    ) async -> [AgentProblem] {
        await probe.open(project.page())
        var problems = probe.errors.map { problem($0, in: project) }

        // An empty field divided by another: «NaN» is the first thing seen.
        let atFirst = await probe.run("window.__lamo.garbage()") ?? ""
        let count = Int(await probe.run("window.__lamo.start()") ?? "") ?? 0
        let filled = await probe.run("window.__lamo.garbage()") ?? ""
        let unseen = await probe.run("window.__lamo.unseen()") ?? ""
        for index in 0..<count {
            let seen = probe.errors.count
            let label = await probe.run("window.__lamo.press(\(index))") ?? ""
            // Errors of promises arrive a moment after the click.
            _ = await probe.run("window.__lamo.look()")
            problems += probe.errors.dropFirst(seen).map {
                problem($0, in: project, pressing: label)
            }
        }
        // Once more, with what the presses have left in `localStorage`: a page
        // that cannot read its own data works only the first time.
        let leftThePage = probe.leftThePage
        let report = await probe.run("window.__lamo.report()")
        if problems.isEmpty, !leftThePage, await probe.run("localStorage.length") != "0" {
            let seen = probe.errors.count
            await probe.open(project.page())
            problems += probe.errors.dropFirst(seen).map {
                problem($0, in: project, reopened: true)
            }
        }
        if problems.isEmpty, !leftThePage,
            let report,
            let presses = try? JSONDecoder().decode([Press].self, from: Data(report.utf8))
        {
            problems = garbage(presses, in: project) + silentButtons(presses, in: project)
            if let shown = [atFirst, filled].first(where: { !$0.isEmpty }) {
                problems.append(
                    AgentProblem(
                        path: scriptPath(of: project),
                        message: "the page shows \(shown) "
                            + (atFirst.isEmpty ? "when its fields are filled in. " : "as soon as it opens. ")
                            + "Before showing a result, check it with Number.isFinite and show 0 "
                            + "when it is not a number.", isBlocking: false))
            }
            if !unseen.isEmpty {
                problems.append(
                    AgentProblem(
                        path: project.entryHTML?.path ?? "index.html",
                        message: "the text of \(unseen) cannot be seen: it has the color of its "
                            + "background. Give --text and --bg different colors.",
                        isBlocking: false))
            }
        }

        var known = Set<String>()
        return problems.filter { known.insert($0.path + "\($0.line ?? 0)" + $0.message).inserted }
    }

    private static func problem(
        _ error: MiniAppPageError, in project: MiniAppProject, pressing label: String? = nil,
        reopened: Bool = false
    ) -> AgentProblem {
        let entry = project.entryHTML
        // A script inside the page: its line is found by its text.
        let line =
            error.path == nil
            ? entry.flatMap { MiniAppDocument.line(of: error.source, in: $0.content) } : error.line
        let place = label.map {
            $0.isEmpty ? " after a button is pressed" : " after \"\($0)\" is pressed"
        }
        return AgentProblem(
            path: error.path ?? entry?.path ?? "index.html", line: line,
            message: error.text
                + (error.text.contains("readonly property")
                    ? " (a const cannot get another value: declare it with let)" : "")
                + (reopened ? " when the app is opened again with the data it saved" : place ?? ""))
    }

    private static func garbage(
        _ presses: [Press], in project: MiniAppProject
    ) -> [AgentProblem] {
        presses.compactMap { press in
            press.garbage.map {
                AgentProblem(
                    path: scriptPath(of: project),
                    message: "after \"\(press.label)\" is pressed, the page shows \($0). "
                        + "Check the variables its handler uses.", isBlocking: false)
            }
        }
    }

    /// The only script of the project, or the page that holds the code.
    private static func scriptPath(of project: MiniAppProject) -> String {
        let scripts = project.files.filter { $0.kind == .script }
        return scripts.count == 1 ? scripts[0].path : project.entryHTML?.path ?? "index.html"
    }

    /// One button without an effect proves nothing: there may be nothing to
    /// reset yet. When not a single one has any, the script is wrong.
    private static func silentButtons(
        _ presses: [Press], in project: MiniAppProject
    ) -> [AgentProblem] {
        let page = project.entryHTML?.path ?? "index.html"
        let dead = presses.filter { !$0.isHandled && !$0.label.isEmpty }
        guard dead.isEmpty else {
            return dead.prefix(3).map {
                AgentProblem(
                    path: page,
                    message: "the button \"\($0.label)\" does nothing: no script listens to it. "
                        + "Add its click handler.", isBlocking: false)
            }
        }
        // «15 %» and «20 %», and the page is the same after both: a handler
        // that calls render() and forgets the number.
        let choices = presses.filter { $0.label.contains(where: \.isNumber) }
        if choices.count > 1, choices.allSatisfy({ $0.changes == false }) {
            let labels = choices.prefix(4).map { "\"\($0.label)\"" }.joined(separator: ", ")
            let first = choices[0].label
            let number = first.firstMatch(of: #/\d+/#).map { String($0.output) } ?? "1"
            return [
                AgentProblem(
                    path: scriptPath(of: project),
                    message: "nothing on the page changes after \(labels). Write each button like "
                        + "<button onclick=\"choose(\(number))\">\(first)</button>, add "
                        + "let chosen = \(number); function choose(value) { chosen = value; render(); } "
                        + "to the script, and use chosen in render().",
                    isBlocking: false)
            ]
        }
        guard !presses.isEmpty, presses.allSatisfy({ $0.effects == 0 }) else { return [] }
        let labels = presses.prefix(4).map { "\"\($0.label)\"" }.joined(separator: ", ")
        return [
            AgentProblem(
                path: scriptPath(of: project),
                message: "the click handler of \(labels) runs, but nothing on the page changes. "
                    + "Check its conditions, and show text with textContent: "
                    + "value works only for input fields.", isBlocking: false)
        ]
    }

    /// Runs before the scripts of the page and counts what they do.
    nonisolated private static let instruments = """
        (() => {
          const presses = [];
          let current = null;
          const note = () => { if (current) current.effects += 1; };
          const wrap = (owner, name) => {
            const original = owner && owner[name];
            if (typeof original !== 'function') return;
            owner[name] = function (...args) { note(); return original.apply(this, args); };
          };
          const watch = (type, name) => {
            const property = Object.getOwnPropertyDescriptor(type.prototype, name);
            Object.defineProperty(type.prototype, name, {
              ...property, set(value) { note(); property.set.call(this, value); }
            });
          };

          const dialogs = ['alert', 'confirm', 'prompt', 'scrollTo', 'scrollBy'];
          for (const name of ['setTimeout', 'setInterval', 'requestAnimationFrame', ...dialogs]) {
            const original = window[name];
            window[name] = (...args) => { note(); return original.apply(window, args); };
          }
          for (const name of ['setItem', 'removeItem', 'clear']) wrap(Storage.prototype, name);
          for (const name of ['fill', 'stroke', 'fillRect', 'clearRect', 'fillText', 'drawImage']) {
            wrap(CanvasRenderingContext2D.prototype, name);
          }
          wrap(HTMLElement.prototype, 'focus');
          wrap(Element.prototype, 'scrollIntoView');
          wrap(HTMLMediaElement.prototype, 'play');
          wrap(window.AudioScheduledSourceNode && AudioScheduledSourceNode.prototype, 'start');
          wrap(window.speechSynthesis, 'speak');
          wrap(navigator.clipboard, 'writeText');
          watch(HTMLInputElement, 'value');
          watch(HTMLInputElement, 'checked');
          watch(HTMLTextAreaElement, 'value');
          watch(HTMLSelectElement, 'value');

          const kinds = ['click', 'submit', 'pointerdown', 'pointerup', 'mousedown', 'mouseup',
            'touchstart', 'touchend'];
          const listening = new WeakSet();
          const listen = EventTarget.prototype.addEventListener;
          EventTarget.prototype.addEventListener = function (kind, ...rest) {
            const target = this || window;
            if (kinds.includes(kind)) listening.add(target);
            return listen.call(target, kind, ...rest);
          };
          const listens = (node) =>
            listening.has(node) || kinds.some((kind) => typeof node['on' + kind] === 'function');
          const isHandled = (button) => {
            if (button.closest('a[href], label, summary')) return true;
            if (['popovertarget', 'commandfor'].some((name) => button.hasAttribute(name))) return true;
            for (let node = button; node; node = node.parentNode) if (listens(node)) return true;
            return listens(window) || Boolean(button.form && listens(button.form));
          };

          const garbage = () =>
            (document.body?.innerText.match(/\\bNaN\\b|\\bInfinity\\b|\\bundefined\\b|\\[object \\w+\\]/) || [])[0];
          const face = () => (document.body?.outerHTML ?? '')
            + [...document.querySelectorAll('input, textarea, select')]
              .map((field) => field.value + field.checked).join('|');
          const parts = (color) => (color.match(/^rgba?\\((.+)\\)$/)?.[1] ?? '')
            .split(/[\\s,/]+/).filter(Boolean).map(Number);
          const light = (color) => {
            const [r, g, b] = color.map((part) => {
              const value = part / 255;
              return value <= 0.04 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
            });
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
          };
          // The color behind an element; nothing when a picture is there.
          const behind = (node) => {
            for (; node; node = node.parentElement) {
              const style = getComputedStyle(node);
              if (style.backgroundImage !== 'none') return null;
              const color = parts(style.backgroundColor);
              if (color.length === 3 || color[3] === 1) return color;
              if (color.length !== 4 || color[3] > 0) return null;
            }
            return null;
          };
          let before = '';
          let hadGarbage = false;
          let buttons = [];
          const observer = new MutationObserver((records) => records.forEach(note));
          window.__lamo = {
            garbage() { return garbage() ?? ''; },
            start() {
              for (const field of document.querySelectorAll('input, textarea')) {
                const types = ['text', 'number', 'search', 'textarea'];
                if (field.value || field.disabled || !types.includes(field.type)) continue;
                field.value = '1';
                field.dispatchEvent(new Event('input', { bubbles: true }));
                field.dispatchEvent(new Event('change', { bubbles: true }));
              }
              const all = 'button, input[type=button], input[type=submit], [role=button], [onclick]';
              buttons = [...document.querySelectorAll(all)].slice(0, 12);
              hadGarbage = Boolean(garbage());
              observer.observe(document, {
                subtree: true, childList: true, attributes: true, characterData: true
              });
              return buttons.length;
            },
            // Only plain text: a game may hide its cards this way on purpose.
            unseen() {
              for (const node of document.querySelectorAll('h1, h2, h3, p, label, li')) {
                const words = [...node.childNodes].filter((child) => child.nodeType === 3)
                  .map((child) => child.data.trim()).join('');
                const style = getComputedStyle(node);
                if (!words || !node.offsetHeight || style.visibility !== 'visible'
                  || style.textShadow !== 'none') continue;
                const text = parts(style.color), back = behind(node);
                if (text.length !== 3 || !back) continue;
                const [a, b] = [light(text), light(back)];
                if ((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) < 1.2) {
                  return `<${node.localName}> (${words.slice(0, 30)})`;
                }
              }
              return '';
            },
            press(index) {
              const button = buttons[index];
              if (!button.isConnected || button.disabled) return '';
              observer.takeRecords();
              const label = (button.textContent || button.value || '').trim().slice(0, 40);
              current = { label, isHandled: isHandled(button), effects: 0 };
              presses.push(current);
              before = face();
              button.click();
              return label;
            },
            look() {
              if (current) current.changes = face() !== before;
              const seen = garbage();
              if (!seen || hadGarbage || !current) return;
              hadGarbage = true;
              current.garbage = seen;
            },
            report() { return JSON.stringify(presses); }
          };
        })();
        """
}
