#if os(iOS)
  import AVFoundation
  import MoneyrillKit
  import SwiftUI
  import VisionKit

  /// The camera, looking for the code in the Mac app's Settings → iPhone. Nothing is recorded; only a code that holds a
  /// server address is taken.
  struct ScanScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let found: (String) -> Void
    @State private var allowed: Bool?
    @State private var wrongCode = false

    /// False on the Simulator and where the camera is switched off for the device: the address is typed instead.
    static var isSupported: Bool {
      #if DEBUG
        if testCode != nil { return true }
      #endif
      return DataScannerViewController.isSupported
    }

    #if DEBUG
      /// For UI tests: `-ui-scan <text>` stands in for the camera seeing a code.
      private static var testCode: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let at = arguments.firstIndex(of: "-ui-scan"), arguments.indices.contains(at + 1) else { return nil }
        return arguments[at + 1]
      }
    #endif

    var body: some View {
      ZStack {
        Color.black.ignoresSafeArea()
        if allowed == true { CodeScanner(found: take).ignoresSafeArea() }
        VStack(spacing: 10) {
          VStack(spacing: 8) {
            Text("Point at the code").font(.serif(38, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
            Text(
              wrongCode
                ? "That is not a Moneyrill code. On your Mac: Settings, then iPhone."
                : "On your Mac: Settings, then iPhone"
            )
            .font(.subheadline).multilineTextAlignment(.center).accessibilityIdentifier("scanHint")
          }
          .padding(.horizontal, 20).padding(.vertical, 14)
          .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 20))
          Spacer()
          if allowed == false {
            Text("Moneyrill may not use the camera. Allow it in Settings, or type the address.")
              .font(.subheadline).multilineTextAlignment(.center)
            Button("Open Settings") {
              if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.bordered).tint(.white)
            Spacer()
          }
          Button { dismiss() } label: {
            Text("Cancel").fontWeight(.medium).foregroundStyle(.white).frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent).controlSize(.large).tint(Color(white: 0.22))
        }
        .foregroundStyle(.white)
        .padding(24)
      }
      .task {
        #if DEBUG
          if let code = Self.testCode { return take(code) }
        #endif
        allowed = await AVCaptureDevice.requestAccess(for: .video)
      }
    }

    private func take(_ text: String) {
      guard (try? ServerAddress(text, allowsLocalNetwork: AppModel.allowsLocalNetwork)) != nil, text.contains("://") else {
        wrongCode = true
        return
      }
      found(text)
      dismiss()
    }
  }

  private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
      let scanner = DataScannerViewController(
        recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
      scanner.delegate = context.coordinator
      return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
      if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
      scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
      let found: (String) -> Void
      init(found: @escaping (String) -> Void) { self.found = found }

      func dataScanner(
        _ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]
      ) {
        for case .barcode(let code) in added {
          if let text = code.payloadStringValue { return found(text) }
        }
      }
    }
  }
#endif
