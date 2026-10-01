import SwiftUI
import Combine

struct ContentView: View {
    // MARK: - Core Engine Instances
    @StateObject private var scannerEngine = DocumentScannerEngine()
    @StateObject private var voiceEngine = VoiceEngine()
    @StateObject private var llmEngine = zLLMEngine()
    
    // MARK: - UI & State Flags
    @State private var statusMessage = "Tap to Speak"
    @State private var selectedLanguage = "en-US"
    @State private var isShowingScanner = false
    @State private var savedFileName: String = ""
    @State private var isAnalyzingWithLLM = false
    @State private var llmSummaryText: String = ""
    
    // MARK: - Supported Global Languages (15 Major World Languages)
    let languages = [
        ("English", "en-US", "🇺🇸"),
        ("Español", "es-ES", "🇪🇸"),
        ("Hindi", "hi-IN", "🇮🇳"),
        ("Tamil", "ta-IN", "🇮🇳"),
        ("Français", "fr-FR", "🇫🇷"),
        ("Mandarin", "zh-CN", "🇨🇳"),
        ("Arabic", "ar-SA", "🇸🇦"),
        ("Portuguese", "pt-BR", "🇧🇷"),
        ("Bengali", "bn-IN", "🇮🇳"),
        ("Russian", "ru-RU", "🇷🇺"),
        ("Japanese", "ja-JP", "🇯🇵"),
        ("German", "de-DE", "🇩🇪"),
        ("Korean", "ko-KR", "🇰🇷"),
        ("Italian", "it-IT", "🇮🇹"),
        ("Turkish", "tr-TR", "🇹🇷")
    ]
    
    var body: some View {
        VStack(spacing: 20) {
            
            // MARK: - Header & Local LLM Badge
            HStack {
                Image(systemName: "shield.fill")
                    .font(.title)
                    .foregroundColor(.blue)
                
                VStack(alignment: .leading) {
                    Text("Vault Guard")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    
                    Text(llmEngine.statusText)
                        .font(.caption2)
                        .foregroundColor(llmEngine.isReady ? .green : .secondary)
                }
                
                Spacer()
            }
            .padding(.horizontal)
            
            // MARK: - Scrollable Language Selector Bar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(languages, id: \.1) { name, code, flag in
                        Button(action: {
                            selectedLanguage = code

                            let ve = voiceEngine
                            let se = scannerEngine

                            if ve.isListening {
                                ve.stopListening()
                                ve.startListening(languageCode: selectedLanguage)
                            } else if ve.isSpeaking {
                                let text = llmSummaryText.isEmpty ? se.recognizedText : llmSummaryText
                                if !text.isEmpty {
                                    ve.speak(text: text, languageCode: selectedLanguage)
                                }
                            }
                        }) {
                            HStack(spacing: 6) {
                                Text(flag)
                                Text(name)
                                    .font(.subheadline)
                                    .bold()
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 14)
                            .background(selectedLanguage == code ? Color.blue : Color(.secondarySystemBackground))
                            .foregroundColor(selectedLanguage == code ? .white : .primary)
                            .cornerRadius(20)
                        }
                    }
                }
                .padding(.horizontal)
            }
            
            Spacer()
            
            // MARK: - Voice Status & Dynamic Red Record Button
            VStack(spacing: 16) {
                Text(voiceEngine.isListening ? "Listening..." : statusMessage)
                    .font(.headline)
                    .foregroundColor(.secondary)
                
                Button(action: {
                    toggleMic()
                }) {
                    Image(systemName: voiceEngine.isListening ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 32))
                        .foregroundColor(.white)
                        .padding(24)
                        .background(
                            Circle()
                                .fill(voiceEngine.isListening ? Color.red : Color.blue)
                                .scaleEffect(voiceEngine.isListening ? (1.0 + voiceEngine.soundLevel * 0.2) : 1.0)
                        )
                }
                .animation(.easeInOut(duration: 0.15), value: voiceEngine.isListening)
                .animation(.easeInOut(duration: 0.15), value: voiceEngine.soundLevel)
            }
            
            Spacer()
            
            // MARK: - Auto Scan Button Trigger
            Button(action: {
                if voiceEngine.isListening { voiceEngine.stopListening() }
                if voiceEngine.isSpeaking { voiceEngine.stopSpeaking() }
                isShowingScanner = true
            }) {
                HStack {
                    Image(systemName: "doc.viewfinder")
                        .font(.title3)
                    Text("Scan Prescription")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.blue.opacity(0.12))
                .foregroundColor(.blue)
                .cornerRadius(14)
            }
            .padding(.horizontal)
            
            // MARK: - Extracted Vault Info & AI Summary Section
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Extracted Vault Info")
                        .font(.caption)
                        .bold()
                        .foregroundColor(.secondary)
                    
                    Spacer()
                    
                    // Trigger Local AI Simplification
                    if !scannerEngine.recognizedText.isEmpty && llmEngine.isReady {
                        Button(action: summarizeDocumentWithAI) {
                            HStack(spacing: 4) {
                                if isAnalyzingWithLLM {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text(isAnalyzingWithLLM ? "Analyzing..." : "Simplify with AI")
                            }
                            .font(.caption)
                            .bold()
                            .foregroundColor(.purple)
                        }
                        .disabled(isAnalyzingWithLLM)
                    }
                    
                    // Audio Readout Control
                    Button(action: {
                        let textToRead = llmSummaryText.isEmpty ? scannerEngine.recognizedText : llmSummaryText
                        if voiceEngine.isSpeaking {
                            voiceEngine.stopSpeaking()
                        } else {
                            voiceEngine.speak(text: textToRead, languageCode: selectedLanguage)
                        }
                    }) {
                        Label(
                            voiceEngine.isSpeaking ? "Stop" : "Read",
                            systemImage: voiceEngine.isSpeaking ? "stop.fill" : "speaker.wave.2.fill"
                        )
                        .font(.caption)
                        .bold()
                    }
                    .disabled(scannerEngine.recognizedText.isEmpty)
                }
                
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if !llmSummaryText.isEmpty {
                            Text("AI Simplified Explanation:")
                                .font(.caption2)
                                .bold()
                                .foregroundColor(.purple)
                            
                            Text(llmSummaryText)
                                .font(.body)
                                .bold()
                                .foregroundColor(.primary)
                            
                            Divider()
                        }
                        
                        Text(scannerEngine.recognizedText.isEmpty ? "No document scanned yet." : scannerEngine.recognizedText)
                            .font(.body)
                            .foregroundColor(scannerEngine.recognizedText.isEmpty ? .secondary : .primary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)
                }
                .frame(maxHeight: 160)
            }
            .padding(.horizontal)
        }
        .padding(.vertical)
        .task {
            // Asynchronously load MLX model weights on launch
            await llmEngine.loadModel()
        }
        .sheet(isPresented: $isShowingScanner) {
            DocumentScannerView(
                isPresented: $isShowingScanner,
                scannerEngine: scannerEngine,
                selectedLanguage: selectedLanguage
            )
        }
    }
    
    // MARK: - Helper Methods
    private func toggleMic() {
        if voiceEngine.isListening {
            voiceEngine.stopListening()
        } else {
            if voiceEngine.isSpeaking {
                voiceEngine.stopSpeaking()
            }
            voiceEngine.startListening(languageCode: selectedLanguage)
        }
    }
    
    private func summarizeDocumentWithAI() {
        guard !scannerEngine.recognizedText.isEmpty else { return }
        isAnalyzingWithLLM = true
        
        Task {
            let prompt = "Explain these medical document contents in simple words for an elderly patient: \(scannerEngine.recognizedText)"
            let result = await llmEngine.generateResponse(prompt: prompt)
            
            await MainActor.run {
                self.llmSummaryText = result
                self.isAnalyzingWithLLM = false
                
                // Read AI result out loud automatically
                self.voiceEngine.speak(text: result, languageCode: self.selectedLanguage)
            }
        }
    }
}

#Preview {
    ContentView()
}
