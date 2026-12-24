import SwiftUI

#if os(macOS)
  extension EnvironmentValues {
    /// Closes the panel this view is in (`dismiss` only knows sheets and pushed pages).
    @Entry var dismissPanel: () -> Void = {}
  }

  extension View {
    /// The web's drawer: a panel over the right of the page with the page dimmed behind it. A click on the dimmed
    /// page, the close button or Escape closes it.
    func sidePanel(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
      modifier(SidePanel(isPresented: isPresented, panel: content))
    }
  }

  private struct SidePanel<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let panel: () -> Panel

    func body(content: Content) -> some View {
      content.blur(radius: isPresented ? 8 : 0).overlay {
        GeometryReader { geo in
          ZStack(alignment: .trailing) {
            if isPresented {
              Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { isPresented = false }
                .transition(.opacity)
              VStack(spacing: 0) {
                HStack {
                  Spacer()
                  Button { isPresented = false } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .medium)).padding(8)
                  }
                  .buttonStyle(.plain)
                  .foregroundStyle(.mutedText)
                  .keyboardShortcut(.cancelAction)
                  .accessibilityLabel("Close")
                }
                .padding(.horizontal, 14).padding(.top, 10)
                panel()
              }
              .frame(width: min(560, max(420, geo.size.width * 0.34)))
              .frame(maxHeight: .infinity, alignment: .top)
              .background(Color.surface)
              .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26, style: .continuous))
              .ignoresSafeArea()
              .transition(.move(edge: .trailing))
            }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          .animation(.easeOut(duration: 0.2), value: isPresented)
        }
      }
    }
  }
#endif
