import MoneyrillKit
import SwiftUI

extension View {
  /// Opens a transaction: a sheet on the iPhone, the web's drawer over the whole window on the Mac.
  func transactionDetail(
    _ item: Binding<MoneyrillKit.Transaction?>, categories: [MoneyrillKit.Category],
    onSaved: @escaping (MoneyrillKit.Transaction) -> Void = { _ in },
    onDeleted: @escaping (String) -> Void = { _ in }
  ) -> some View {
    #if os(macOS)
      modifier(OpensDrawer(item: item, categories: categories, onSaved: onSaved, onDeleted: onDeleted))
    #else
      sheet(item: item) {
        TransactionDetailSheet(transaction: $0, categories: categories, onSaved: onSaved, onDeleted: onDeleted)
      }
    #endif
  }
}

#if os(macOS)
  /// What the window's drawer shows. The drawer covers the top bar too, so it belongs to the window, not to a page.
  struct TransactionDrawer {
    let transaction: MoneyrillKit.Transaction
    let categories: [MoneyrillKit.Category]
    let onSaved: (MoneyrillKit.Transaction) -> Void
    let onDeleted: (String) -> Void
    let onClose: () -> Void
  }

  private struct OpensDrawer: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var item: MoneyrillKit.Transaction?
    let categories: [MoneyrillKit.Category]
    let onSaved: (MoneyrillKit.Transaction) -> Void
    let onDeleted: (String) -> Void

    func body(content: Content) -> some View {
      content.onChange(of: item?.id, initial: true) { old, new in
        if let item {
          model.drawer = TransactionDrawer(
            transaction: item, categories: categories, onSaved: onSaved, onDeleted: onDeleted,
            onClose: { self.item = nil })
        } else if old != new {
          model.drawer = nil
        }
      }
    }
  }
#endif
