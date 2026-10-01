import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Hub
import Tokenizers
import Combine
import MLXHuggingFace
// MARK: - Dedicated Local LLM Engine
final class zLLMEngine: ObservableObject {
    @Published var isReady = false
    @Published var statusText = "Initializing local LLM..."
    
    private var modelContainer: ModelContainer?

    @MainActor
    func loadModel() async {
        statusText = "Preparing local medical model..."
        
        // 1. Locate pre-bundled model folder in App Bundle
        guard let modelFolderURL = Bundle.main.url(forResource: "Qwen2.5-0.5B-Instruct-4bit", withExtension: nil) else {
            self.statusText = "Error: Local model folder missing in app bundle."
            return
        }

        do {
            // 2. Initialize configuration with local bundle URL directly
            let configuration = ModelConfiguration(directory: modelFolderURL)
            
            // 3. Load model container using configuration (uses default local tokenizer loader)
            self.modelContainer = try await LLMModelFactory.shared.loadContainer(
                from: modelFolderURL,
                using: #huggingFaceTokenizerLoader()
            )
            
            self.isReady = true
            self.statusText = "LLM Ready (100% Offline)"
        } catch {
            self.statusText = "Failed to load local model: \(error.localizedDescription)"
        }
    }

    func generateResponse(prompt: String) async -> String {
        guard let modelContainer = modelContainer else {
            return "Model not initialized."
        }

        let systemPrompt = "You are Vault Guard, an offline medical assistant for elderly users. Keep responses clear, simple, and brief."

        do {
            let messages: [[String: String]] = [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": prompt]
            ]

            return try await modelContainer.perform { context in
                let userInput = UserInput(messages: messages)
                let input = try await context.processor.prepare(input: userInput)
                
                let stream = try MLXLMCommon.generate(
                    input: input,
                    parameters: GenerateParameters(temperature: 0.3),
                    context: context
                )
                
                var fullOutput = ""
                for await generation in stream {
                    switch generation {
                    case .chunk(let text):
                        fullOutput += text
                    default:
                        break
                    }
                }
                
                return fullOutput
            }
        } catch {
            return "Error generating response: \(error.localizedDescription)"
        }
    }
}
