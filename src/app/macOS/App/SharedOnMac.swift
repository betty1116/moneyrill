import AppKit
import SwiftUI

// The iPhone screens (src/app/iOS/App) are shared with the Mac app. These stand in for the few iPhone-only modifiers they use,
// so the shared files compile unchanged here: each does what makes sense on a Mac (mostly nothing).

/// A Mac window has no navigation bar whose title could be large or inline.
enum NavigationBarTitleDisplayModeOnMac { case automatic, inline, large }

extension View {
  func navigationBarTitleDisplayMode(_ mode: NavigationBarTitleDisplayModeOnMac) -> some View { self }
}

/// Lists on a Mac reorder by dragging without an edit mode; this keeps `.environment(\.editMode, ...)` compiling.
enum EditMode: Sendable { case inactive, transient, active }

private struct EditModeKey: EnvironmentKey {
  static let defaultValue: Binding<EditMode>? = nil
}

extension EnvironmentValues {
  var editMode: Binding<EditMode>? {
    get { self[EditModeKey.self] }
    set { self[EditModeKey.self] = newValue }
  }
}

/// A Mac has a hardware keyboard: the iPhone's keyboard choices change nothing here.
enum KeyboardTypeOnMac { case `default`, asciiCapable, numberPad, decimalPad, numbersAndPunctuation, emailAddress, URL, phonePad }

extension View {
  func keyboardType(_ type: KeyboardTypeOnMac) -> some View { self }
}

/// The iPhone pushes a list for a long picker; on a Mac a pop-up menu is the native control.
extension PickerStyle where Self == MenuPickerStyle {
  static var navigationLink: MenuPickerStyle { .menu }
}

/// No on-screen keyboard to capitalise with on a Mac.
struct TextInputAutocapitalizationOnMac: Sendable {
  static let never = Self(), words = Self(), sentences = Self(), characters = Self()
}

extension View {
  func textInputAutocapitalization(_ style: TextInputAutocapitalizationOnMac?) -> some View { self }
}

/// Mac lists reorder and delete without an edit mode, so the iPhone's Edit button has nothing to switch.
struct EditButton: View {
  var body: some View { EmptyView() }
}

/// The iPhone's top bar corners, as the Mac window toolbar's equivalents.
extension ToolbarItemPlacement {
  static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
  static var topBarLeading: ToolbarItemPlacement { .navigation }
  /// The iPhone's bottom toolbar: a Mac window keeps such buttons in its toolbar.
  static var bottomBar: ToolbarItemPlacement { .automatic }
}

/// A search field the iPhone keeps under its navigation bar goes where the Mac puts search: the toolbar.
enum NavigationBarDrawerDisplayModeOnMac { case automatic, always }

extension SearchFieldPlacement {
  static func navigationBarDrawer(displayMode: NavigationBarDrawerDisplayModeOnMac) -> SearchFieldPlacement { .toolbar }
}

/// Section spacing in iPhone lists; Mac lists space their sections themselves.
extension View {
  func listSectionSpacing(_ spacing: CGFloat) -> some View { self }
}

/// The iPhone can keep a menu open after a choice; a Mac menu closes, as Mac menus do.
enum MenuDismissOnMac { case automatic, enabled, disabled }

extension View {
  func menuActionDismissBehavior(_ behavior: MenuDismissOnMac) -> some View { self }
}

/// `UIPasteboard.general.string = …` on a Mac: the general pasteboard.
@MainActor
final class UIPasteboard {
  static let general = UIPasteboard()
  var string: String? {
    get { NSPasteboard.general.string(forType: .string) }
    set {
      NSPasteboard.general.clearContents()
      if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
    }
  }
}
