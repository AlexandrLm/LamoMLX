#if DEBUG
    import Foundation

    extension ChatModel {
        /// Run the app with `--smoke-test` to verify the model end to end from the CLI.
        func runSmokeTest() async {
            await engine.runSmokeTest()
        }

        /// A ready conversation backed by `PreviewInferenceEngine`.
        static func preview() -> ChatModel {
            let model = ChatModel(engine: PreviewInferenceEngine())
            model.phase = .ready
            return model
        }

        static func previewWithConversation() -> ChatModel {
            let model = preview()
            model.messages = [
                ChatMessage(role: .user, text: "Привет! Что ты умеешь?"),
                ChatMessage(
                    role: .assistant,
                    text: "Я работаю прямо на устройстве: могу ответить на вопрос, объяснить код или помочь с текстом.",
                    reasoning:
                        "Пользователь здоровается и спрашивает о возможностях. Отвечу кратко и предложу примеры.",
                    metrics: .sample(speed: 42)
                ),
            ]
            return model
        }
    }
#endif
