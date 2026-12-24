import SwiftUI

#if os(macOS)
  /// The Mac's settings pages are the web's: a column of cards, each an icon, a serif title, a line of explanation,
  /// then its controls (src/web/components/settings/SettingsCard.tsx). The iPhone keeps its grouped forms.
  struct SettingsCards<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) { content }
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollIndicators(.never)
    }
  }

  struct SettingsCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var icon: String?
    let title: String
    var description: String?
    @ViewBuilder let content: Content

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        if let icon {
          Image(systemName: icon)
            .font(.system(size: 17))
            .foregroundStyle(.sage)
            .frame(width: 45, height: 45)
            .background(Color.sage.opacity(0.14), in: Circle())
            .padding(.bottom, 20)
        }
        Text(title).font(.serif(24)).foregroundStyle(.textColor).padding(.bottom, 12)
        if let description {
          Text(description)
            .font(.caption)
            .foregroundStyle(.mutedText)
            .frame(maxWidth: 510, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 20)
        }
        content
      }
      .padding(28)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
      .overlay {
        if scheme == .dark { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.hairline) }
      }
      .buttonStyle(SettingsButtonStyle())
      .toggleStyle(.zenSwitch)
      .textFieldStyle(.roundedBorder)
      .labeledContentStyle(SettingsRow())
    }
  }

  /// Buttons side by side, wrapping when the card is narrow (the web's ButtonRow).
  struct SettingsButtons<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
      FlowLayout(spacing: 10) { content }.padding(.vertical, 6)
    }
  }

  /// The web's small grey print under a card's controls.
  struct Fineprint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
      Text(text).font(.caption2).foregroundStyle(.mutedText).fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }
  }

  /// The web's pill buttons: a muted fill; the prominent one (`.primary`) light on dark.
  struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.caption.weight(.medium))
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .foregroundStyle(prominent ? Color.page : Color.textColor)
        .background(prominent ? Color.textColor : Color.mutedSurface, in: Capsule())
        .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
        .contentShape(Capsule())
    }
  }

  extension ButtonStyle where Self == SettingsButtonStyle {
    static var settingsPrimary: SettingsButtonStyle { SettingsButtonStyle(prominent: true) }
  }

  /// The web's page pills (Reports' Cash flow, Spending, Income; Filters): the chosen one light on dark, the others
  /// on the muted fill; `outlined` adds an edge instead.
  struct PillStyle: ButtonStyle {
    let selected: Bool
    var outlined = false

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .font(.caption.weight(.medium))
        .padding(.horizontal, 15)
        .padding(.vertical, 8)
        .foregroundStyle(selected ? Color.page : Color.textColor.opacity(0.85))
        .background(selected ? Color.textColor : outlined ? Color.clear : Color.mutedSurface, in: Capsule())
        .overlay { if outlined { Capsule().strokeBorder(.hairline) } }
        .opacity(configuration.isPressed ? 0.7 : 1)
        .contentShape(Capsule())
    }
  }

  /// A label and its value on one line, with a hairline under it (the web's summary rows).
  struct SettingsRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
      HStack(alignment: .firstTextBaseline) {
        configuration.label.font(.caption).foregroundStyle(.mutedText)
        Spacer(minLength: 16)
        configuration.content.font(.caption).foregroundStyle(.textColor).multilineTextAlignment(.trailing)
      }
      .padding(.vertical, 10)
      .overlay(alignment: .bottom) { Rectangle().fill(.hairline).frame(height: 1) }
    }
  }

#endif
