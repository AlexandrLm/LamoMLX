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
        /// `NaN` or `undefined` that the press brought to the page.
        let garbage: String?
    }

    private static func use(
        _ project: MiniAppProject, in probe: MiniAppPageProbe
    ) async -> [AgentProblem] {
        await probe.open(project.page())
        var problems = probe.errors.map { problem($0, in: project) }

        let count = Int(await probe.run("window.__lamo.start()") ?? "") ?? 0
        for index in 0..<count {
            let seen = probe.errors.count
            let label = await probe.run("window.__lamo.press(\(index))") ?? ""
            // Errors of promises arrive a moment after the click.
            _ = await probe.run("window.__lamo.look()")
            problems += probe.errors.dropFirst(seen).map {
                problem($0, in: project, pressing: label)
            }
        }
        if problems.isEmpty, !probe.leftThePage,
            let report = await probe.run("window.__lamo.report()"),
            let presses = try? JSONDecoder().decode([Press].self, from: Data(report.utf8))
        {
            problems = garbage(presses, in: project) + silentButtons(presses, in: project)
        }

        var known = Set<String>()
        return problems.filter { known.insert($0.path + "\($0.line ?? 0)" + $0.message).inserted }
    }

    private static func problem(
        _ error: MiniAppPageError, in project: MiniAppProject, pressing label: String? = nil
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
            message: error.text + (place ?? ""))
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
            (document.body?.innerText.match(/\\bNaN\\b|\\bundefined\\b|\\[object \\w+\\]/) || [])[0];
          let hadGarbage = false;
          let buttons = [];
          const observer = new MutationObserver((records) => records.forEach(note));
          window.__lamo = {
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
            press(index) {
              const button = buttons[index];
              if (!button.isConnected || button.disabled) return '';
              observer.takeRecords();
              const label = (button.textContent || button.value || '').trim().slice(0, 40);
              current = { label, isHandled: isHandled(button), effects: 0 };
              presses.push(current);
              button.click();
              return label;
            },
            look() {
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
