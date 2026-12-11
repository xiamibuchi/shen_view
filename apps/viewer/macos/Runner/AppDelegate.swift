import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
import os.signpost
import Darwin

@main
class AppDelegate: FlutterAppDelegate {
  private var instanceChannel: FlutterMethodChannel?
  private var externalOpen: ExternalOpenBridge?
  private var fileOperations: FileOperationsBridge?
  private var macIntegration: MacIntegrationBridge?
  private var pendingFiles: [String] = []
  private var dartReady = false

  override init() {
    super.init()
    // Configure workers before Flutter creates its engine and caches the environment.
    if getenv("VK_DRIVER_FILES") == nil && getenv("VK_ICD_FILENAMES") == nil,
       let driver = Bundle.main.resourceURL?.appendingPathComponent("codecs/vulkan/icd.d/MoltenVK_icd.json"),
       FileManager.default.fileExists(atPath: driver.path) {
      setenv("VK_DRIVER_FILES", driver.path, 1)
    }
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    // Flutter normally starts the engine when the view appears. The first
    // frame must be prepared while the window is still hidden.
    let controller = mainFlutterWindow?.contentViewController as? FlutterViewController
    controller?.engine.run(withEntrypoint: nil)
  }

  func registerInstanceChannel(on controller: FlutterViewController) {
    externalOpen = ExternalOpenBridge(controller: controller)
    fileOperations = FileOperationsBridge(controller: controller)
    macIntegration = MacIntegrationBridge(controller: controller)
    let channel = FlutterMethodChannel(name: "shenview/app_instance",
                                      binaryMessenger: controller.engine.binaryMessenger)
    instanceChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "ready":
        self.dartReady = true
        let files = self.pendingFiles
        self.pendingFiles.removeAll()
        result(files)
      case "newInstance":
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = call.arguments as? [String] ?? []
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "instance_launch_failed", message: error.localizedDescription, details: nil))
            } else { result(nil) }
          }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  override func application(_ sender: NSApplication, open urls: [URL]) {
    let files = urls.filter { $0.isFileURL }.map { $0.path }
    if files.isEmpty { super.application(sender, open: urls); return }
    receiveFiles(files)
  }

  override func application(_ sender: NSApplication, openFiles filenames: [String]) {
    receiveFiles(filenames)
    sender.reply(toOpenOrPrint: .success)
  }

  private func receiveFiles(_ filenames: [String]) {
    if dartReady {
      instanceChannel?.invokeMethod("openFiles", arguments: filenames)
    } else {
      pendingFiles.append(contentsOf: filenames)
    }
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if dartReady { instanceChannel?.invokeMethod("openFiles", arguments: [String]()) }
    return false
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

private final class FileOperationsBridge {
  private let channel: FlutterMethodChannel

  init(controller: FlutterViewController) {
    channel = FlutterMethodChannel(name: "shenview/file_operations",
                                  binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "invalid_arguments", message: "No file selected", details: nil))
        return
      }
      let url = URL(fileURLWithPath: path)
      guard FileManager.default.fileExists(atPath: path) else {
        result(FlutterError(code: "file_missing", message: "The file no longer exists", details: nil))
        return
      }
      switch call.method {
      case "reveal":
        NSWorkspace.shared.activateFileViewerSelecting([url])
        result(nil)
      case "copyFile":
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.writeObjects([url as NSURL]) {
          result(nil)
        } else {
          result(FlutterError(code: "clipboard_failed", message: "Unable to copy the file", details: nil))
        }
      case "trash":
        do {
          try FileManager.default.trashItem(at: url, resultingItemURL: nil)
          result(nil)
        } catch {
          result(FlutterError(code: "trash_failed", message: error.localizedDescription, details: nil))
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class ExternalOpenBridge {
  private let channel: FlutterMethodChannel
  private weak var controller: FlutterViewController?
  private var choosing = false

  init(controller: FlutterViewController) {
    self.controller = controller
    channel = FlutterMethodChannel(name: "shenview/external_open",
                                  binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_arguments", message: "Invalid file arguments", details: nil))
        return
      }
      switch call.method {
      case "applications":
        let path = args["path"] as? String
        let ext = (args["extension"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        DispatchQueue.global(qos: .userInitiated).async {
          let workspace = NSWorkspace.shared
          let apps: [URL]
          if let path = path {
            let file = URL(fileURLWithPath: path)
            let scoped = file.startAccessingSecurityScopedResource()
            apps = workspace.urlsForApplications(toOpen: file)
            if scoped { file.stopAccessingSecurityScopedResource() }
          } else if let type = UTType(filenameExtension: ext) {
            apps = workspace.urlsForApplications(toOpen: type)
          } else { apps = [] }
          DispatchQueue.main.async {
            var seen = Set<String>()
            let candidates = apps.filter { app in
              !Self.isViewer(app) && seen.insert(app.standardizedFileURL.path).inserted
            }.prefix(8)
            result(candidates.map { app -> [String: Any] in
              var value: [String: Any] = [
                "id": app.path,
                "name": FileManager.default.displayName(atPath: app.path)
                  .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards]),
              ]
              if let icon = Self.icon(app) { value["icon"] = FlutterStandardTypedData(bytes: icon) }
              return value
            })
          }
        }
      case "open", "choose":
        guard let path = args["path"] as? String, FileManager.default.fileExists(atPath: path) else {
          result(FlutterError(code: "file_missing", message: "The image no longer exists", details: nil))
          return
        }
        let file = URL(fileURLWithPath: path)
        if call.method == "open", let app = args["application"] as? String {
          self.open(file, with: URL(fileURLWithPath: app), result: result)
        } else if call.method == "choose" {
          self.choose(file, result: result)
        } else {
          result(FlutterError(code: "invalid_arguments", message: "No application selected", details: nil))
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func isViewer(_ app: URL) -> Bool {
    app.resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath() ||
      Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
  }

  private static func icon(_ app: URL) -> Data? {
    let image = NSImage(size: NSSize(width: 32, height: 32))
    image.lockFocus()
    NSWorkspace.shared.icon(forFile: app.path).draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
    image.unlockFocus()
    guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
    return bitmap.representation(using: .png, properties: [:])
  }

  private func choose(_ file: URL, result: @escaping FlutterResult) {
    guard !choosing else { result(false); return }
    choosing = true
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = false
    panel.treatsFilePackagesAsDirectories = false
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard let self = self else { result(false); return }
      self.choosing = false
      guard response == .OK, let app = panel.url else { result(false); return }
      self.open(file, with: app, result: result)
    }
    if let window = controller?.view.window {
      panel.beginSheetModal(for: window, completionHandler: completion)
    } else { panel.begin(completionHandler: completion) }
  }

  private func open(_ file: URL, with app: URL, result: @escaping FlutterResult) {
    guard !Self.isViewer(app), Bundle(url: app) != nil else {
      result(FlutterError(code: "invalid_application", message: "Choose an application other than ShenView", details: nil))
      return
    }
    let scoped = file.startAccessingSecurityScopedResource()
    NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
      if scoped { file.stopAccessingSecurityScopedResource() }
      DispatchQueue.main.async {
        if let error = error {
          result(FlutterError(code: "open_failed", message: error.localizedDescription, details: nil))
        } else { result(true) }
      }
    }
  }
}

// The runtime switch also enables native events before Dart's entry point.
enum NativeStartupTrace {
  static let enabled = ProcessInfo.processInfo.environment["SHENVIEW_STARTUP_TRACE"] == "1"
  private static let log = OSLog(subsystem: "com.shenview.startup", category: "Startup")
  private static var channel: FlutterMethodChannel?
  private static var presented = false

  static func mark(_ name: String, uptimeUs: UInt64? = nil, data: [String: Any] = [:]) {
    guard enabled else { return }
    os_signpost(.event, log: log, name: "Startup", "%{public}@", name)
    var event: [String: Any] = [
      "name": name, "source": "native", "pid": ProcessInfo.processInfo.processIdentifier,
      "uptimeUs": uptimeUs ?? DispatchTime.now().uptimeNanoseconds / 1000,
    ]
    event.merge(data) { _, new in new }
    if let data = try? JSONSerialization.data(withJSONObject: event),
       let line = String(data: data, encoding: .utf8) {
      print("SHENVIEW_TRACE \(line)")
      fflush(stdout)
    }
  }

  static func register(on controller: FlutterViewController) {
    guard enabled else { return }
    let bridge = FlutterMethodChannel(name: "shenview/startup_trace",
                                      binaryMessenger: controller.engine.binaryMessenger)
    channel = bridge
    bridge.setMethodCallHandler { [weak controller] call, result in
      switch call.method {
      case "clock":
        result(["enabled": enabled, "uptimeUs": DispatchTime.now().uptimeNanoseconds / 1000])
      case "snapshot":
        if enabled, let name = call.arguments as? String {
          var snapshot = resources()
          if let window = controller?.view.window {
            snapshot["windowNumber"] = window.windowNumber
            snapshot["windowIsKey"] = window.isKeyWindow
            snapshot["windowIsVisible"] = window.isVisible
            snapshot["windowIsMiniaturized"] = window.isMiniaturized
            snapshot["screenScale"] = window.backingScaleFactor
            snapshot["edrHeadroom"] = window.screen?.maximumExtendedDynamicRangeColorComponentValue
          }
          mark(name, data: snapshot)
        }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func resources() -> [String: Any] {
    var data: [String: Any] = [:]
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    if status == KERN_SUCCESS {
      data["rssBytes"] = info.resident_size
      data["footprintBytes"] = info.phys_footprint
    }
    var usage = rusage()
    if getrusage(RUSAGE_SELF, &usage) == 0 {
      data["cpuUs"] = Int64(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1_000_000
        + Int64(usage.ru_utime.tv_usec) + Int64(usage.ru_stime.tv_usec)
    }
    return data
  }

  static func hdrPresented(at time: CFTimeInterval) {
    guard enabled, !presented, time > 0 else { return }
    presented = true
    mark("native.hdr.first_presented", uptimeUs: UInt64(time * 1_000_000))
  }
}
