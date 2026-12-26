import Foundation

/// The look of every mini app. A small model writes plain HTML and a script;
/// this sheet turns it into a page made for a phone: large targets, both
/// appearances, safe areas, lists and fields that look native.
///
/// Everything sits in a cascade layer, so any rule the page brings wins.
nonisolated enum MiniAppKit {
    /// Classes the model is told about. The rest works by element.
    static let classes = ["card", "row", "grid", "big", "muted", "primary", "danger", "done"]

    static let styleSheet = """
        @layer lamo {
        :root {
          color-scheme: light dark;
          --bg: light-dark(#f2f2f2, #000);
          --surface: light-dark(#fff, #171717);
          --control: light-dark(#e2e2e2, #2a2a2a);
          --text: light-dark(#000, #f2f2f2);
          --text-2: light-dark(#555, #a6a6a6);
          --line: light-dark(rgb(0 0 0 / .1), rgb(255 255 255 / .12));
          --accent: #c7ff00;
          --on-accent: #000;
          --check: light-dark(#3e6b00, #c7ff00);
          --danger: light-dark(#b00020, #ff5c6c);
          --radius: 14px;
        }
        *, ::before, ::after { box-sizing: border-box; }
        [hidden] { display: none !important; }
        html {
          background: var(--bg); font-size: 17px;
          -webkit-text-size-adjust: 100%; text-size-adjust: 100%;
        }
        /* The text size set on the iPhone. */
        @supports (-webkit-touch-callout: none) { html { font: -apple-system-body; } }
        body {
          margin: 0 auto; max-width: 560px; min-height: 100dvh;
          padding: 12px max(16px, env(safe-area-inset-right)) calc(28px + env(safe-area-inset-bottom))
            max(16px, env(safe-area-inset-left));
          display: grid; grid-template-columns: minmax(0, 1fr); align-content: start; gap: 14px;
          font: 1rem/1.4 -apple-system, system-ui, sans-serif;
          color: var(--text); background: var(--bg);
          overflow-wrap: anywhere;
          -webkit-tap-highlight-color: transparent;
        }

        /* A box with blocks inside is a column, a box with controls is a row.
           `:where` keeps these weaker than any class. */
        :where(div, main, section, article, aside, header, footer, form, fieldset, dialog[open]):where(:has(> :is(
          h1, h2, h3, h4, p, ul, ol, div, section, article, form, fieldset, table, canvas, label,
          textarea, progress, hr))) {
          display: grid; grid-template-columns: minmax(0, 1fr); gap: 14px;
        }
        :where(div, main, section, article, aside, header, footer, form, fieldset, p):where(:has(> :is(
          button, input, select, output)):not(:has(> :is(
          h1, h2, h3, h4, p, ul, ol, div, section, article, form, fieldset, table, canvas, label,
          textarea, progress, hr)))), .row {
          display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px;
        }
        :is(body, main, div) > :is(div, main, section, article, form, header, footer) { width: 100%; }
        header, footer, fieldset { padding: 0; border: 0; margin: 0; min-width: 0; }

        h1, h2, h3, h4, p, ul, ol, dl, dd, figure, blockquote, pre { margin: 0; }
        h1 { font-size: 1.75rem; line-height: 1.15; letter-spacing: -.02em; font-weight: 700; }
        h2 { font-size: 1.25rem; line-height: 1.25; font-weight: 650; }
        h3, h4 { font-size: 1rem; font-weight: 650; }
        small, .muted, label, th, figcaption, legend { color: var(--text-2); font-size: .88rem; }
        button :is(small, .muted) { color: inherit; opacity: .75; }
        a { color: inherit; }
        hr { width: 100%; border: 0; border-top: 1px solid var(--line); margin: 0; }
        .big {
          font-size: clamp(44px, 17vw, 76px); line-height: 1.1; font-weight: 700;
          letter-spacing: -.03em; text-align: center; font-variant-numeric: tabular-nums;
        }
        .row > :is(.big, span, strong, b) { flex: 1 1 auto; }
        .danger { color: var(--danger); }
        .done { color: var(--text-2); text-decoration: line-through; }

        button, input:is([type=button], [type=submit], [type=reset]) {
          appearance: none; font: inherit; font-weight: 600; color: var(--text);
          min-height: 48px; min-width: 48px; padding: 10px 18px; margin: 0;
          border: 0; border-radius: var(--radius); background: var(--control);
          cursor: pointer; touch-action: manipulation;
          -webkit-user-select: none; user-select: none;
          transition: transform .12s, opacity .12s;
        }
        button:active { transform: scale(.97); opacity: .8; }
        button:disabled { opacity: .4; }
        button:focus-visible { outline: 2px solid var(--check); outline-offset: 2px; }
        :is(div, main, section, article, footer, form, p, .row) > button { flex: 1 1 auto; }
        .primary, button[type=submit], input[type=submit], form > button:not([type]),
        input:not([type=checkbox], [type=radio], [type=range]) + button {
          background: var(--accent); color: var(--on-accent);
        }
        button.danger { background: var(--control); color: var(--danger); }

        input, select, textarea {
          font: inherit; font-size: max(16px, 1em) !important; color: var(--text);
          margin: 0; width: 100%; min-width: 0; min-height: 48px; padding: 10px 14px;
          border: 1px solid var(--line); border-radius: var(--radius); background: var(--surface);
        }
        input, textarea, select, button { max-width: 100%; }
        :is(input, select, textarea):focus { outline: 2px solid var(--check); outline-offset: -1px; }
        ::placeholder { color: var(--text-2); opacity: .8; }
        textarea { min-height: 112px; resize: vertical; }
        select {
          appearance: none; padding-right: 40px;
          background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='12' height='8' fill='none' stroke='%23808080' stroke-width='2' stroke-linecap='round'%3E%3Cpath d='m1 1.5 5 5 5-5'/%3E%3C/svg%3E");
          background-repeat: no-repeat; background-position: right 16px center;
        }
        :is(div, form, p, .row, li) > :is(input, select) { flex: 3 1 7em; width: auto; }
        :is(body, main) > :is(input, select) { width: 100%; }
        input[type=color] { padding: 4px; }
        input:is([type=checkbox], [type=radio]) {
          flex: none; width: 24px; height: 24px; min-height: 24px; padding: 0; margin: 0;
          accent-color: var(--check);
        }
        input[type=range] {
          min-height: 36px; padding: 0; border: 0; background: none; accent-color: var(--check);
        }
        label:has(> :is(input, select, textarea)) { display: grid; gap: 6px; }
        label:has(> input:is([type=checkbox], [type=radio])) {
          display: flex; align-items: center; gap: 12px; color: inherit; font-size: inherit;
          min-height: 40px;
        }
        label + :is(input, select, textarea, div, output) { margin-top: -8px; }

        ul, ol, details { padding: 0; border-radius: 18px; background: var(--surface); }
        ul, li { list-style: none; }
        ol > li { list-style: decimal inside; }
        :is(ul, ol, tbody):empty { display: none; }
        li { padding: 12px 16px; }
        ul > li { display: flex; align-items: center; flex-wrap: wrap; gap: 6px 12px; min-height: 50px; }
        li + li { border-top: 1px solid var(--line); }
        li > :is(span, label, div, p) { flex: 1 1 0; min-width: 40%; }
        li > button {
          flex: none; margin-left: auto; min-height: 36px; min-width: 36px; padding: 4px 12px;
          border-radius: 10px; font-size: .88rem;
        }
        li > button + button { margin-left: 0; }
        li:has(> input:checked, > label > input:checked) > :is(span, label) {
          color: var(--text-2); text-decoration: line-through;
        }
        details { padding: 14px 16px; }
        summary { font-weight: 600; cursor: pointer; }

        .card, article, body > fieldset {
          padding: 16px; border-radius: 18px; background: var(--surface);
        }
        .card .card { padding: 0; background: none; }
        .card ul { margin: -4px -16px; background: none; }
        .grid {
          display: grid; gap: 10px;
          grid-template-columns: repeat(auto-fit, minmax(min(72px, 100%), 1fr));
        }

        table { width: 100%; border-collapse: collapse; font-variant-numeric: tabular-nums; }
        th { text-align: left; font-weight: 500; }
        th, td { padding: 10px 8px; border-bottom: 1px solid var(--line); }
        progress, meter {
          appearance: none; display: block; width: 100%; height: 14px; border: 0;
          border-radius: 7px; overflow: hidden; background: var(--control);
        }
        progress::-webkit-progress-bar { background: var(--control); }
        progress::-webkit-progress-value { background: var(--accent); border-radius: 7px; }
        img, svg, video { max-width: 100%; height: auto; }
        canvas { display: block; margin-inline: auto; border-radius: 12px; touch-action: none; }
        dialog {
          width: min(92vw, 440px); padding: 20px; border: 0; border-radius: 24px;
          color: var(--text); background: var(--surface);
        }
        dialog::backdrop { background: rgb(0 0 0 / .5); }
        pre, code { font-family: ui-monospace, monospace; font-size: .88rem; white-space: pre-wrap; }
        @media (prefers-reduced-motion: reduce) { * { transition: none !important; } }
        }
        """

    /// Runs in the page. The palette follows the background the page chose, so
    /// text stays readable on it, and a page wider than the screen is fitted
    /// the way a photo is: a board of 600 points still works by touch.
    static let script = """
        (() => {
          const luminance = (color) => {
            const parts = (color.match(/[\\d.]+/g) || []).map(Number);
            if (!color.startsWith('rgb') || parts.length < 3 || parts[3] === 0) return null;
            return (0.299 * parts[0] + 0.587 * parts[1] + 0.114 * parts[2]) / 255;
          };
          const backdrop = () => {
            for (const node of [document.body, document.documentElement]) {
              const style = getComputedStyle(node);
              const stops = style.backgroundImage.match(/rgba?\\([^)]+\\)/g) || [];
              const values = (stops.length ? stops : [style.backgroundColor])
                .map(luminance).filter((value) => value !== null);
              if (values.length) return values.reduce((a, b) => a + b) / values.length;
            }
            return null;
          };
          const follow = () => {
            const value = document.body && backdrop();
            if (value === null || value === undefined) return;
            const scheme = value < 0.45 ? 'dark' : 'light';
            const root = document.documentElement;
            if (root.dataset.scheme === scheme) return;
            root.dataset.scheme = scheme;
            root.style.colorScheme = scheme;
          };
          const fit = () => {
            const viewport = document.querySelector('meta[name=viewport]');
            const width = document.documentElement.scrollWidth;
            if (!viewport || width <= window.innerWidth + 2 || viewport.dataset.fitted) return;
            viewport.dataset.fitted = '1';
            viewport.content = 'width=' + Math.min(width, 1200) + ', viewport-fit=cover';
          };
          const settle = () => { follow(); fit(); };
          document.addEventListener('DOMContentLoaded', settle);
          window.addEventListener('load', () => setTimeout(settle, 60));
          matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => {
            const root = document.documentElement;
            root.style.colorScheme = '';
            delete root.dataset.scheme;
            follow();
          });
        })();
        """

    /// For a page with a design of its own: only what a phone needs. The page
    /// was drawn on white, like every page on the web, so it stays light
    /// unless its background is dark.
    static let baseSheet = """
        @layer lamo {
        :root { color-scheme: light; }
        *, ::before, ::after { box-sizing: border-box; }
        [hidden] { display: none !important; }
        html { -webkit-text-size-adjust: 100%; text-size-adjust: 100%; background: #fff; }
        body {
          font-family: -apple-system, system-ui, sans-serif; overflow-wrap: anywhere;
          -webkit-tap-highlight-color: transparent;
        }
        button, input, select, textarea { font: inherit; touch-action: manipulation; }
        input, select, textarea { font-size: max(16px, 1em) !important; max-width: 100%; }
        button { cursor: pointer; -webkit-user-select: none; user-select: none; }
        img, svg, video { max-width: 100%; }
        }
        """

    /// Added to the kit for a page that sets colors in a few places.
    static let lightOnly = "@layer lamo { :root { color-scheme: light; } }"

    enum Look {
        /// Everything comes from the kit.
        case kit
        /// The kit in its light appearance, under a few colors of the page.
        case lightKit
        /// The page has a design of its own.
        case own
    }

    /// Whether a finished page changes with the appearance of the system.
    static func followsSystem(_ page: String) -> Bool {
        fillsScreen(page) && !page.contains(lightOnly)
    }

    /// Whether a finished page leaves room at the edges of the screen itself.
    static func fillsScreen(_ page: String) -> Bool { page.contains(styleSheet) }

    /// - Parameter styles: the style sheets that are not in the page itself.
    static func look(html: String, styles: [String]) -> Look {
        let sheets = (styles + html.matches(of: #/<style[^>]*>([\s\S]*?)</style/#.ignoresCase())
            .map { String($0.output.1) })
            .joined(separator: "\n")
        let body = #/(?:^|[\s,}])(?:body|html|:root)\s*(?:,[^{}]*)?\{[^}]*\b(?:background|background-color|color|font|font-family)\s*:/#
        if sheets.contains(body) { return .own }
        let color = #/(?:background|background-color|[^-]color)\s*:(?!\s*(?:var|inherit|transparent|none))/#
        let hasInlineBackground = html.contains(#/style\s*=\s*"[^"]*background[^"]*"/#.ignoresCase())
        return hasInlineBackground || sheets.contains(color) ? .lightKit : .kit
    }
}
