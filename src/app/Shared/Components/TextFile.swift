import SwiftUI
import UniformTypeIdentifiers

/// A CSV made on the device, written only when it is shared.
struct CSVFile: Transferable {
  let name: String
  let text: @Sendable () -> String

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text().utf8) }
      .suggestedFileName { $0.name }
  }
}
