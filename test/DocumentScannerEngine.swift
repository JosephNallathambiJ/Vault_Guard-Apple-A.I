import SwiftUI
import Vision
import Combine
import PhotosUI
import VisionKit

// MARK: - Core Document Scanner Engine
@MainActor
class DocumentScannerEngine: ObservableObject {
    @Published var recognizedText: String = ""
    @Published var isProcessing: Bool = false
    
    // MARK: - Process Photo Selected from Local Gallery
    func processPhotoPickerItem(_ item: PhotosPickerItem, languageCode: String = "en-US") {
        isProcessing = true
        recognizedText = "Loading photo from gallery..."
        
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    self.recognizedText = "Failed to load image from photo library."
                    self.isProcessing = false
                    return
                }
                
                // Save locally on MainActor / Local Storage
                let fileName = "Rx_Gallery_\(Int(Date().timeIntervalSince1970))"
                _ = saveImageToLocalFolder(image: image, fileName: fileName)
                
                // Trigger OCR
                processImage(image, languageCode: languageCode)
                
            } catch {
                self.recognizedText = "Photo Library Error: \(error.localizedDescription)"
                self.isProcessing = false
            }
        }
    }
    
    // MARK: - Save Image Locally to App Sandbox
    func saveImageToLocalFolder(image: UIImage, fileName: String) -> URL? {
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        
        let fileManager = FileManager.default
        guard let documentsDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        
        let fileURL = documentsDirectory.appendingPathComponent("\(fileName).jpg")
        
        do {
            try data.write(to: fileURL)
            return fileURL
        } catch {
            print("[DocumentScannerEngine] Error saving image: \(error)")
            return nil
        }
    }
    
    // MARK: - Process Vision OCR
    func processImage(_ image: UIImage, languageCode: String = "en-US") {
        guard let cgImage = image.cgImage else {
            self.recognizedText = "Invalid image format."
            self.isProcessing = false
            return
        }
        
        isProcessing = true
        recognizedText = "Processing scan..."
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            let request = VNRecognizeTextRequest { [weak self] request, error in
                guard let self = self else { return }
                
                if let error = error {
                    Task { @MainActor in
                        self.recognizedText = "OCR Failed: \(error.localizedDescription)"
                        self.isProcessing = false
                    }
                    return
                }
                
                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    Task { @MainActor in
                        self.recognizedText = "No text detected."
                        self.isProcessing = false
                    }
                    return
                }
                
                let extractedText = observations.compactMap { observation in
                    observation.topCandidates(1).first?.string
                }.joined(separator: "\n")
                
                Task { @MainActor in
                    let cleanedText = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.recognizedText = cleanedText.isEmpty ? "No readable text found." : cleanedText
                    self.isProcessing = false
                }
            }
            
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            
            let baseLanguage = String(languageCode.prefix(2))
            request.recognitionLanguages = [languageCode, baseLanguage]
            
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                Task { @MainActor in
                    self.recognizedText = "OCR Execution Error: \(error.localizedDescription)"
                    self.isProcessing = false
                }
            }
        }
    }
}

// MARK: - UIViewControllerRepresentable for Native Camera Scanner
struct VisionCameraRepresentable: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onCompletion: ([UIImage]) -> Void
    
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scannerViewController = VNDocumentCameraViewController()
        scannerViewController.delegate = context.coordinator
        return scannerViewController
    }
    
    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: VisionCameraRepresentable
        
        init(_ parent: VisionCameraRepresentable) {
            self.parent = parent
        }
        
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var images: [UIImage] = []
            for i in 0..<scan.pageCount {
                images.append(scan.imageOfPage(at: i))
            }
            parent.onCompletion(images)
            parent.isPresented = false
        }
        
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.isPresented = false
        }
        
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            print("[VisionCameraRepresentable] Camera error: \(error.localizedDescription)")
            parent.isPresented = false
        }
    }
}

// MARK: - Unified Gallery & Scanner Sheet View
struct DocumentScannerView: View {
    @Binding var isPresented: Bool
    @ObservedObject var scannerEngine: DocumentScannerEngine
    var selectedLanguage: String
    
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    @State private var isShowingCamera: Bool = false
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer()
                
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 60))
                    .foregroundColor(.blue)
                
                Text("Add Prescription")
                    .font(.title2)
                    .bold()
                
                // MARK: - Dual Action Button Stack
                VStack(spacing: 16) {
                    // Option 1: Native Camera Document Scanner
                    Button {
                        if VNDocumentCameraViewController.isSupported {
                            isShowingCamera = true
                        } else {
                            print("[VaultGuard] Camera hardware is unavailable in the iOS Simulator. Test via Photo Library.")
                        }
                    } label: {
                        Label("Scan with Camera", systemImage: "camera.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(14)
                    }
                    
                    // Option 2: Local Photo Library Picker
                    PhotosPicker(
                        selection: $selectedPhotoItem,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        Label("Select from Photo Library", systemImage: "photo.on.rectangle")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.secondary.opacity(0.15))
                            .foregroundColor(.primary)
                            .cornerRadius(14)
                    }
                }
                .padding(.horizontal)
                
                Spacer()
            }
            .navigationTitle("Scan Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isPresented = false
                    }
                }
            }
            // Camera Sheet Integration
            .fullScreenCover(isPresented: $isShowingCamera) {
                VisionCameraRepresentable(isPresented: $isShowingCamera) { scannedImages in
                    guard let primaryImage = scannedImages.first else { return }
                    
                    let fileName = "Rx_Camera_\(Int(Date().timeIntervalSince1970))"
                    _ = scannerEngine.saveImageToLocalFolder(image: primaryImage, fileName: fileName)
                    scannerEngine.processImage(primaryImage, languageCode: selectedLanguage)
                    
                    isPresented = false
                }
            }
            // iOS 17+ signature fix for Photo Gallery Selection
            .onChange(of: selectedPhotoItem) { _, newItem in
                if let newItem = newItem {
                    scannerEngine.processPhotoPickerItem(newItem, languageCode: selectedLanguage)
                    isPresented = false
                }
            }
        }
    }
}
