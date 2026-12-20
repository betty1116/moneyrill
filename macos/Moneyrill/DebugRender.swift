#if DEBUG
  import AppKit

  /// Development only (never in a release build): MONEYRILL_RENDER=<file.png> draws the window's contents into a
  /// bitmap with the view hierarchy, not the screen, so it works while the Mac is locked or the display is off.
  /// MONEYRILL_RENDER_SIZE=WxH sets the content size first; MONEYRILL_RENDER_DELAY waits for the data to load.
  @MainActor enum DebugRender {
    static func scheduleIfRequested() {
      let env = ProcessInfo.processInfo.environment
      guard let path = env["MONEYRILL_RENDER"] else { return }
      let delay = Double(env["MONEYRILL_RENDER_DELAY"] ?? "") ?? 14
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(delay))
        guard let window = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 300 }) else {
          NSApp.terminate(nil)
          return
        }
        if let size = env["MONEYRILL_RENDER_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
          window.setContentSize(NSSize(width: size[0], height: size[1]))
          window.layoutIfNeeded()
          try? await Task.sleep(for: .seconds(4))
        }
        if let view = window.contentView?.superview ?? window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        {
          view.cacheDisplay(in: view.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
      }
    }
  }
#endif
