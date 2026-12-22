import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
import UserNotifications

/// Asks the Rust side whether the program was started for a job with no
/// window, like `--mcp` for an agent. It does the job and gives the exit
/// code, or -1 when the app should open as usual.
@_silgen_name("somme_run_mode")
private func sommeRunMode(_ arg: UnsafePointer<CChar>) -> Int32

@main
enum Main {
  static func main() {
    // A program that goes away while Somme writes to it (a language
    // server, git, an agent's connection) must give Somme an error, not
    // end it. Rust programs do this on their own; this one starts in
    // Swift. Programs Somme starts get the usual signal back.
    signal(SIGPIPE, SIG_IGN)
    let args = CommandLine.arguments
    if args.count > 1 {
      let code = args[1].withCString { sommeRunMode($0) }
      if code >= 0 {
        exit(code)
      }
    }
    _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
  }
}

class AppDelegate: FlutterAppDelegate {
  override func applicationWillFinishLaunching(_ notification: Notification) {
    // Holding a key repeats it, as a terminal needs. Without this the Mac
    // shows its accent picker instead.
    UserDefaults.standard.set(false, forKey: "ApplePressAndHoldEnabled")
    addApplicationLifecycleDelegate(OpenWith.shared)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// Files and folders the Mac asks Somme to open: "Open With" in Finder, or a
/// drop on the app's icon. They wait here until the app asks for them. After
/// that it is told at once.
class OpenWith: NSObject, FlutterAppLifecycleDelegate {
  static let shared = OpenWith()

  private var waiting: [String] = []
  private var channel: FlutterMethodChannel?
  private var listening = false

  func listen(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "somme/open", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "waiting" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.listening = true
      result(self.waiting)
      self.waiting = []
    }
    self.channel = channel
  }

  @objc(handleOpenURLs:) func handleOpen(_ urls: [URL]) -> Bool {
    let paths = urls.filter { $0.isFileURL }.map { $0.path }
    if paths.isEmpty {
      return false
    }
    if listening {
      channel?.invokeMethod("open", arguments: paths)
    } else {
      waiting.append(contentsOf: paths)
    }
    return true
  }
}

/// What only the Mac can do for the app: notes in the notification center,
/// and the bar over every app while an agent uses this computer's screen.
class NativeBits: NSObject {
  static let shared = NativeBits()

  private var channel: FlutterMethodChannel?
  private var bar: NSPanel?
  private var barSaid: NSTextField?
  private var barStop: NSButton?

  func listen(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "somme/native", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "notify":
        self?.notify(title: args?["title"] as? String ?? "", body: args?["body"] as? String ?? "")
        result(nil)
      case "screenBar":
        if let who = args?["who"] as? String {
          self?.showBar(who: who)
        } else {
          self?.hideBar()
        }
        result(nil)
      case "pasteImage":
        result(self?.pastedImage())
      case "pastePictures":
        result(self?.pastedPictures(from: args?["board"] as? String) ?? [])
      case "reduceMotion":
        result(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    // The app follows "Reduce motion" when it is turned on or off.
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.channel?.invokeMethod("reduceMotion", arguments: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
  }

  /// The picture on the clipboard, for a board: an image file copied in
  /// Finder as its own bytes, or a copied picture as PNG. Nil when there is
  /// none.
  private func pastedImage() -> FlutterStandardTypedData? {
    let board = NSPasteboard.general
    let kinds = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "tiff", "tif"]
    if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
       let url = urls.first(where: { kinds.contains($0.pathExtension.lowercased()) }),
       let data = try? Data(contentsOf: url) {
      let ext = url.pathExtension.lowercased()
      // What Flutter draws as it is goes as it is; the rest as PNG.
      if ["png", "jpg", "jpeg", "gif", "webp", "bmp"].contains(ext) { return FlutterStandardTypedData(bytes: data) }
      if let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) { return FlutterStandardTypedData(bytes: png) }
    }
    return copiedPicture(board).map { FlutterStandardTypedData(bytes: $0.data) }
  }

  /// The picture data on the clipboard, and the file ending it goes by. Apps
  /// differ in what they copy: PNG, TIFF, or only a JPEG or HEIC, as chat
  /// apps do.
  private func copiedPicture(_ board: NSPasteboard) -> (data: Data, ending: String)? {
    if let png = board.data(forType: .png) { return (png, "png") }
    let jpeg = NSPasteboard.PasteboardType(UTType.jpeg.identifier)
    if let data = board.data(forType: jpeg) { return (data, "jpg") }
    for type in board.types ?? [] where UTType(type.rawValue)?.conforms(to: .image) == true {
      if let data = board.data(forType: type), let png = asPNG(data) { return (png, "png") }
    }
    // Whatever else the Mac can read as a picture.
    if let image = NSImage(pasteboard: board), let tiff = image.tiffRepresentation, let png = asPNG(tiff) { return (png, "png") }
    return nil
  }

  private func asPNG(_ data: Data) -> Data? {
    NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
  }

  /// The pictures a paste into a terminal means, each as the path of its file
  /// or as bytes to save. Empty when the text on the clipboard is meant.
  /// A test names a clipboard of its own.
  private func pastedPictures(from name: String?) -> [[String: Any]] {
    let board = name.map { NSPasteboard(name: NSPasteboard.Name($0)) } ?? NSPasteboard.general
    // Picture files. They come with their names as text.
    if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
      let pictures = urls.compactMap { url -> [String: Any]? in
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return nil }
        let ending = url.pathExtension.lowercased()
        let known = ["png", "jpg", "jpeg", "gif", "webp"].contains(ending)
        // A file kept inside another app is only open to Somme, not to the
        // programs in its terminals, so those get a copy.
        let inApp = url.path.contains("/Library/Containers/") || url.path.contains("/Library/Group Containers/")
        if known && !inApp { return ["path": url.path] }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if known { return ["bytes": FlutterStandardTypedData(bytes: data), "ending": ending] }
        return asPNG(data).map { ["bytes": FlutterStandardTypedData(bytes: $0), "ending": "png"] }
      }
      // With other files among them, it is not about the pictures.
      if pictures.count == urls.count { return pictures }
    }
    // Spreadsheets and documents add a picture of the text they copy.
    if let text = board.string(forType: .string), !text.isEmpty { return [] }
    return copiedPicture(board).map { [["bytes": FlutterStandardTypedData(bytes: $0.data), "ending": $0.ending]] } ?? []
  }

  /// Posts a note to the notification center. A newer note with the same
  /// title replaces the older one. The Mac asks the user once whether Somme
  /// may show notes; after a no, nothing is posted.
  private func notify(title: String, body: String) {
    let center = UNUserNotificationCenter.current()
    let post = {
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      center.add(UNNotificationRequest(identifier: title, content: content, trigger: nil))
    }
    center.getNotificationSettings { settings in
      switch settings.authorizationStatus {
      case .notDetermined:
        center.requestAuthorization(options: [.alert]) { granted, _ in
          if granted {
            post()
          }
        }
      case .denied:
        break
      default:
        post()
      }
    }
  }

  /// Shows the bar at the top of the screen. It floats over every app and
  /// never takes the keyboard. Its Stop takes control back, like Esc.
  private func showBar(who: String) {
    hideBar()
    let size = NSSize(width: 560, height: 58)
    let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let origin = NSPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 8)
    let panel = NSPanel(
      contentRect: NSRect(origin: origin, size: size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isMovable = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

    let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    glass.material = .hudWindow
    glass.state = .active
    glass.blendingMode = .behindWindow
    glass.wantsLayer = true
    glass.layer?.cornerRadius = 14
    glass.layer?.masksToBounds = true

    let said = NSTextField(labelWithString: "Somme is controlling this computer. Press Esc to stop.")
    said.font = .systemFont(ofSize: 13, weight: .medium)
    said.lineBreakMode = .byTruncatingTail
    said.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let forWho = NSTextField(labelWithString: "For \(who)")
    forWho.font = .systemFont(ofSize: 11)
    forWho.textColor = .secondaryLabelColor
    forWho.lineBreakMode = .byTruncatingTail
    forWho.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let words = NSStackView(views: [said, forWho])
    words.orientation = .vertical
    words.alignment = .leading
    words.spacing = 2
    words.setContentHuggingPriority(.defaultLow, for: .horizontal)

    let stop = NSButton(title: "Stop", target: self, action: #selector(stopTapped))
    stop.bezelStyle = .rounded
    stop.setContentHuggingPriority(.required, for: .horizontal)

    var parts: [NSView] = [words, stop]
    if #available(macOS 11.0, *), let picture = NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: nil) {
      let icon = NSImageView(image: picture)
      icon.contentTintColor = .labelColor
      icon.setContentHuggingPriority(.required, for: .horizontal)
      parts.insert(icon, at: 0)
    }
    let row = NSStackView(views: parts)
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 12
    row.translatesAutoresizingMaskIntoConstraints = false
    glass.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 16),
      row.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -14),
      row.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
    ])

    panel.contentView = glass
    panel.orderFrontRegardless()
    bar = panel
    barSaid = said
    barStop = stop
  }

  @objc private func stopTapped() {
    barSaid?.stringValue = "Stopping\u{2026}"
    barStop?.isEnabled = false
    channel?.invokeMethod("stopScreen", arguments: nil)
  }

  private func hideBar() {
    bar?.orderOut(nil)
    bar = nil
    barSaid = nil
    barStop = nil
  }
}
