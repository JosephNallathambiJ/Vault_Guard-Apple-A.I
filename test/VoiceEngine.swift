import SwiftUI
import Speech
import AVFoundation
import Combine

// MARK: - Voice Engine
@MainActor
final class VoiceEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    
    @Published var transcribedText: String = ""
    @Published var isListening: Bool = false
    @Published var isSpeaking: Bool = false
    @Published var activeLanguageCode: String = "en-US"
    @Published var soundLevel: CGFloat = 0.0
    
    enum SupportedLanguage: String, CaseIterable {
        case spanish = "es-ES"
        case hindi = "hi-IN"
        case tamil = "ta-IN"
        case french = "fr-FR"
        
        var displayName: String {
            switch self {
            case .spanish: return "Español"
            case .hindi: return "Hindi"
            case .tamil: return "Tamil"
            case .french: return "Français"
            }
        }
        
        var flag: String {
            switch self {
            case .spanish: return "🇪🇸"
            case .hindi: return "🇮🇳"
            case .tamil: return "🇮🇳"
            case .french: return "🇫🇷"
            }
        }
    }
    
    override init() {
        super.init()
        synthesizer.delegate = self
    }
    
    func toggleListening(languageCode: String) {
        if isListening {
            stopListening()
            if activeLanguageCode == languageCode {
                return
            }
        }
        
        startListening(languageCode: languageCode)
    }
    
    func startListening(languageCode: String) {
        self.activeLanguageCode = languageCode
        self.transcribedText = ""
        self.isListening = true
        
        let locale = Locale(identifier: languageCode)
        let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
        
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if status != .authorized {
                    self.transcribedText = "Permission denied."
                    self.stopListening()
                    return
                }
                self.beginAudioSession(recognizer: recognizer)
            }
        }
    }
    
    private func beginAudioSession(recognizer: SFSpeechRecognizer) {
        stopSpeaking()
        
        recognitionTask?.cancel()
        recognitionTask = nil
        
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("[VaultGuard] Audio session error: \(error.localizedDescription)")
        }
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            stopListening()
            return
        }
        
        recognitionRequest.requiresOnDeviceRecognition = false
        recognitionRequest.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)
        
        let hardwareFormat = inputNode.outputFormat(forBus: 0)
        let recordingFormat = (hardwareFormat.sampleRate > 0 && hardwareFormat.channelCount > 0)
            ? hardwareFormat
            : AVAudioFormat(standardFormatWithSampleRate: 44100.0, channels: 1)!
        
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            self?.calculateAudioLevel(buffer: buffer)
        }
        
        audioEngine.prepare()
        
        do {
            try audioEngine.start()
        } catch {
            print("[VaultGuard] Engine start failed: \(error.localizedDescription)")
            stopListening()
            return
        }
        
        recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let result = result {
                    self.transcribedText = result.bestTranscription.formattedString
                }
                if let error = error {
                    let nsError = error as NSError
                    if nsError.domain == "kAFAssistantErrorDomain" && (nsError.code == 1110 || nsError.code == 203) {
                        return
                    }
                    self.stopListening()
                } else if result?.isFinal ?? false {
                    self.stopListening()
                }
            }
        }
    }
    
    func stopListening() {
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        
        self.isListening = false
        self.soundLevel = 0.0
    }
    
    private func calculateAudioLevel(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }
        let channelDataValue = Array(UnsafeBufferPointer(start: channelData, count: Int(buffer.frameLength)))
        
        var rms: Float = 0
        for value in channelDataValue {
            rms += value * value
        }
        rms = sqrt(rms / Float(buffer.frameLength))
        let normalizedLevel = CGFloat(min(max(rms * 5.0, 0.0), 1.0))
        
        Task { @MainActor [weak self] in
            self?.soundLevel = normalizedLevel
        }
    }
    
    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        self.isSpeaking = false
    }

    func speak(text: String, languageCode: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        // Stop recognition & previous speech
        stopListening()
        stopSpeaking()

        // Configure audio session specifically for playback (overrides silent switch)
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try audioSession.setActive(true)
        } catch {
            print("[VaultGuard] Speech Audio Session setup error: \(error.localizedDescription)")
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: languageCode) ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.45 // Optimized speed for elderly clarity
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        self.activeLanguageCode = languageCode
        self.isSpeaking = true
        synthesizer.speak(utterance)
    }

    // MARK: - AVSpeechSynthesizerDelegate
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
}

// MARK: - View Component
struct VaultGuardMainView: View {
    @StateObject private var voiceEngine = VoiceEngine()
    @StateObject private var scannerEngine = DocumentScannerEngine()
    
    @State private var selectedLanguageCode: String = "ta-IN"
    @State private var isShowingScannerSheet: Bool = false
    
    var body: some View {
        VStack(spacing: 20) {
            
            // Header Title
            HStack {
                Image(systemName: "shield.fill")
                    .foregroundColor(.blue)
                    .font(.title2)
                Text("Vault Guard")
                    .font(.title)
                    .fontWeight(.bold)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 10)
            
            // Language Selection Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(VoiceEngine.SupportedLanguage.allCases, id: \.rawValue) { lang in
                        Button(action: {
                            selectedLanguageCode = lang.rawValue
                            if voiceEngine.isListening {
                                voiceEngine.toggleListening(languageCode: lang.rawValue)
                            }
                        }) {
                            HStack(spacing: 4) {
                                Text(lang.flag)
                                Text(lang.displayName)
                                    .font(.subheadline)
                                    .fontWeight(.medium)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(selectedLanguageCode == lang.rawValue ? Color.blue : Color(UIColor.systemGray6))
                            .foregroundColor(selectedLanguageCode == lang.rawValue ? .teal : .primary)
                            .cornerRadius(20)
                        }
                    }
                }
                .padding(.horizontal)
            }
            
            Spacer()
            
            // Listening Text Status
            Text(voiceEngine.isListening ? "Listening..." : "Tap to Speak")
                .font(.body)
                .foregroundColor(.gray)
            
            // Central Mic Button
            Button(action: {
                voiceEngine.toggleListening(languageCode: selectedLanguageCode)
            }) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 44))
                    .foregroundColor(.white)
                    .frame(width: 110, height: 110)
                    .background(
                        Circle()
                            .fill(voiceEngine.isListening ? Color.red : Color.blue)
                            .shadow(color: (voiceEngine.isListening ? Color.red : Color.blue).opacity(0.4), radius: 12)
                            .scaleEffect(voiceEngine.isListening ? (1.0 + voiceEngine.soundLevel * 0.15) : 1.0)
                    )
            }
            .animation(.easeInOut(duration: 0.15), value: voiceEngine.isListening)
            .animation(.easeInOut(duration: 0.15), value: voiceEngine.soundLevel)
            
            Spacer()
            
            // Bottom Action - Scan Prescription Button
            Button(action: {
                isShowingScannerSheet = true
            }) {
                HStack {
                    Image(systemName: "doc.viewfinder")
                    Text("Scan Prescription")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.blue.opacity(0.12))
                .foregroundColor(.blue)
                .cornerRadius(12)
            }
            .padding(.horizontal)
            
            // Extracted Vault Info Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Extracted Vault Info")
                        .font(.caption)
                        .foregroundColor(.gray)
                    Spacer()
                    
                    // Tapable Read Button
                    Button(action: {
                        let currentText = scannerEngine.recognizedText.isEmpty ? voiceEngine.transcribedText : scannerEngine.recognizedText
                        if voiceEngine.isSpeaking {
                            voiceEngine.stopSpeaking()
                        } else {
                            voiceEngine.speak(text: currentText, languageCode: selectedLanguageCode)
                        }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: voiceEngine.isSpeaking ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            Text(voiceEngine.isSpeaking ? "Stop" : "Read")
                        }
                        .font(.caption)
                        .fontWeight(.bold)
                        .foregroundColor(.blue)
                    }
                }
                
                let displayContent = scannerEngine.recognizedText.isEmpty ?
                    (voiceEngine.transcribedText.isEmpty ? "No document scanned yet." : voiceEngine.transcribedText) :
                    scannerEngine.recognizedText
                
                Text(displayContent)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .padding(.top, 2)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(UIColor.systemGray6).opacity(0.6))
            .cornerRadius(12)
            .padding(.horizontal)
            .padding(.bottom, 10)
        }
        .sheet(isPresented: $isShowingScannerSheet) {
            DocumentScannerView(
                isPresented: $isShowingScannerSheet,
                scannerEngine: scannerEngine,
                selectedLanguage: selectedLanguageCode
            )
        }
    }
}
