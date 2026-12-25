#if DEBUG
    import Foundation

    extension AgentTools {
        /// Run with `--tools-smoke-test` to check the three network tools without
        /// loading a model.
        static func runSmokeTest() async {
            var failed = false

            do {
                let results = try await WebSearchTool.perform(
                    query: .init(query: "Большой театр"), configuration: .load(),
                    request: .init()
                ).text
                print("TOOLS SEARCH:\n\(String(results.prefix(700)))")
                if !results.contains("http") {
                    failed = true
                }
            } catch {
                print("TOOLS SEARCH FAILED: \(error.localizedDescription)")
                failed = true
            }

            do {
                let report = try await WeatherTool.weather(location: "Москва")
                print("TOOLS WEATHER:\n\(report)")
                if !report.contains("°C") {
                    failed = true
                }
            } catch {
                print("TOOLS WEATHER FAILED: \(error.localizedDescription)")
                failed = true
            }

            do {
                guard let url = URL(string: "https://example.com") else {
                    throw ToolFailure.badURL
                }
                let page = try await LinkReaderTool.read(url: url)
                print("TOOLS LINK:\n\(String(page.prefix(500)))")
                if !page.localizedCaseInsensitiveContains("example") {
                    failed = true
                }
            } catch {
                print("TOOLS LINK FAILED: \(error.localizedDescription)")
                failed = true
            }

            print(failed ? "TOOLS FAILED" : "TOOLS OK")
            exit(failed ? 1 : 0)
        }
    }
#endif
