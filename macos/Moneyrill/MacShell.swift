import MoneyrillKit
import SwiftUI

/// What the last change did, shown briefly at the foot of the window (the iPhone shell's toast, for the Mac shell).
struct NoticeToast: ViewModifier {
  @Environment(AppModel.self) private var model
  var bottom: CGFloat = 16

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        if let notice = model.notice {
          Text(notice)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.onInk)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ink, in: Capsule())
            .padding(.bottom, bottom)
            .transition(.opacity)
            .task(id: notice) {
              try? await Task.sleep(for: .seconds(3))
              if !Task.isCancelled { model.notice = nil }
            }
        }
      }
      .animation(.default, value: model.notice)
  }
}
