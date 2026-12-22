import MoneyrillKit
import SwiftUI

/// First run: where is your Moneyrill? Scan the code the Mac app shows, or type the address.
struct ServerScreen: View {
  @Environment(AppModel.self) private var model
  @State private var address = AppModel.suggestedServer
  @State private var error: String?
  @State private var busy = false
  @State private var typing = false
  @State private var scanning = false

  var body: some View {
    #if os(iOS)
      Group { if typing || !ScanScreen.isSupported { form } else { welcome } }
        .fullScreenCover(isPresented: $scanning) {
          ScanScreen { code in
            address = code
            connect()
          }
        }
    #else
      form // the Mac app is its own server and never asks
    #endif
  }

  #if os(iOS)
    private var welcome: some View {
      EntryPage {
        LogoMark()
        EntryHeading(
          title: "Connect to your Moneyrill",
          text: "Your data lives on your Mac, or on a server you run. This app shows it to you.")
        VStack(alignment: .leading, spacing: 16) {
          step(1, "On your Mac, open Moneyrill")
          step(2, "Go to Settings, then iPhone")
          step(3, "Scan the code you see there")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.surface, in: RoundedRectangle(cornerRadius: 20))
        if let error { EntryError(message: error) }
        VStack(spacing: 8) {
          PrimaryButton(busy ? "Connecting…" : "Scan the code") {
            error = nil
            scanning = true
          }
          .disabled(busy)
          Button("Type the address instead") {
            error = nil
            typing = true
          }
          .frame(minHeight: 44)
          .disabled(busy)
        }
      }
    }

    private func step(_ number: Int, _ text: String) -> some View {
      HStack(spacing: 12) {
        Text("\(number)").font(.footnote.weight(.semibold))
          .frame(width: 28, height: 28).background(.soft, in: Circle())
        Text(text).font(.subheadline)
      }
      .accessibilityElement(children: .combine)
    }
  #endif

  private var form: some View {
    EntryForm {
      Section {
        TextField("https://money.example.com", text: $address)
          .textContentType(.URL)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(.go)
          .onSubmit(connect)
          .accessibilityIdentifier("server")
      } header: {
        Text("Server address")
      } footer: {
        Text("Enter the address of your Moneyrill server.")
      }
      if let error { ErrorSection(message: error) }
      Section {
        PrimaryButton(busy ? "Connecting…" : "Connect", action: connect)
          .disabled(busy || address.trimmingCharacters(in: .whitespaces).isEmpty)
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      #if os(iOS)
        if ScanScreen.isSupported {
          Section {
            Button("Scan the code instead") {
              error = nil
              typing = false
            }
            .frame(maxWidth: .infinity)
            .disabled(busy)
          }
        }
      #endif
    }
  }

  private func connect() {
    guard !busy else { return }
    busy = true
    error = nil
    Task {
      do {
        try await model.connect(to: address)
      } catch {
        // Most often the phone is simply not on the private network.
        let hint = address.contains(".ts.net") && !(error is ServerAddressError)
        self.error = error.localizedDescription + (hint ? " Check that Tailscale is on, on this iPhone." : "")
      }
      busy = false
    }
  }
}

#if os(iOS)
  /// A page before sign-in: over the logo's line, scrolling when the text is large or the keyboard is up.
  struct EntryPage<Content: View>: View {
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) { content }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 24)
          .padding(.top, 40)
          .padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollDismissesKeyboard(.interactively)
      .safeAreaInset(edge: .bottom) {
        if let footer { Text(footer).font(.caption2).foregroundStyle(.mutedText).padding(.bottom, 8) }
      }
      .background(alignment: .bottom) {
        ZStack {
          RillShape(filled: true).fill(Color.sage.opacity(0.1))
          RillShape().stroke(Color.sage.opacity(0.45), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        .frame(height: 190)
        .frame(maxHeight: .infinity, alignment: .bottom) // so it can reach the very bottom, past the safe area
        .ignoresSafeArea()
        .accessibilityHidden(true)
      }
      .background(.page)
      .foregroundStyle(.textColor)
      .tint(.sage)
    }
  }

  struct EntryHeading: View {
    let title: String
    let text: String

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text(title).font(.pageTitle).accessibilityAddTraits(.isHeader)
        Text(text).font(.callout).foregroundStyle(.mutedText)
      }
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  struct EntryError: View {
    let message: String

    var body: some View {
      Label {
        Text(message).accessibilityIdentifier("error")
      } icon: {
        Image(systemName: "exclamationmark.triangle")
      }
      .font(.subheadline).foregroundStyle(.negative)
    }
  }
#endif

/// The screens before sign-in: the wordmark over a system form.
struct EntryForm<Content: View>: View {
  var footer: String?
  @ViewBuilder let content: Content

  var body: some View {
    Form {
      Section {
        Wordmark(size: 44).frame(maxWidth: .infinity)
      }
      .listRowBackground(Color.clear)
      content
      if let footer {
        Section {
        } footer: {
          Text(footer).frame(maxWidth: .infinity)
        }
      }
    }
    .scrollContentBackground(.hidden)
    .scrollDismissesKeyboard(.interactively)
    .background(.page)
    .tint(.sage)
  }
}

struct ErrorSection: View {
  let message: String

  var body: some View {
    Section {
      Label {
        Text(message).accessibilityIdentifier("error")
      } icon: {
        Image(systemName: "exclamationmark.triangle")
      }
      .foregroundStyle(.negative)
    }
  }
}
