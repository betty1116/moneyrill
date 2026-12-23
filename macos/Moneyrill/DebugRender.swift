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
        // MONEYRILL_CLICKS="500,300 640,420": clicks at those points (from the top left), a few seconds apart.
        for click in env["MONEYRILL_CLICKS"]?.split(separator: " ") ?? [] {
          let at = click.split(separator: ",").compactMap { Double($0) }
          guard at.count == 2 else { continue }
          for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSEvent.mouseEvent(
              with: type, location: NSPoint(x: at[0], y: window.frame.height - at[1]), modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
              eventNumber: 0, clickCount: 1, pressure: 1
            ).map(window.sendEvent)
          }
          try? await Task.sleep(for: .seconds(Double(env["MONEYRILL_CLICK_WAIT"] ?? "") ?? 3))
        }
        if let view = window.contentView?.superview ?? window.contentView,
          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        {
          view.cacheDisplay(in: view.bounds, to: rep)
          // An open sheet is its own window: draw it over the page where it sits.
          if let sheet = window.attachedSheet, let sheetView = sheet.contentView?.superview ?? sheet.contentView,
            let sheetRep = sheetView.bitmapImageRepForCachingDisplay(in: sheetView.bounds),
            let context = NSGraphicsContext(bitmapImageRep: rep)
          {
            sheetView.cacheDisplay(in: sheetView.bounds, to: sheetRep)
            let origin = NSPoint(x: sheet.frame.minX - window.frame.minX, y: sheet.frame.minY - window.frame.minY)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor.black.withAlphaComponent(0.35).setFill()
            view.bounds.fill(using: .sourceOver)
            sheetRep.draw(in: NSRect(origin: origin, size: sheet.frame.size))
            NSGraphicsContext.restoreGraphicsState()
          }
          try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
      }
    }
  }
#endif
