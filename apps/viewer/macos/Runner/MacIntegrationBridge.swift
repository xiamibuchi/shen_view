import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers
import CoreServices

final class MacIntegrationBridge: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
  private let channel: FlutterMethodChannel
  private weak var controller: FlutterViewController?
  private var picker: NSSharingServicePicker?
  private var sharingResult: FlutterResult?
  private let finderQueue = DispatchQueue(label: "shenview.finder-order")
  private let associationQueue = DispatchQueue(label: "shenview.associations", qos: .utility)
  private var activationObserver: NSObjectProtocol?

  init(controller: FlutterViewController) {
    self.controller = controller
    channel = FlutterMethodChannel(name: "shenview/mac_integration",
                                  binaryMessenger: controller.engine.binaryMessenger)
    super.init()
    activationObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
    ) { [weak self] notification in
      guard let self = self, let window = notification.object as? NSWindow,
            window === self.controller?.view.window else { return }
      if let observer = self.activationObserver { NotificationCenter.default.removeObserver(observer) }
      self.activationObserver = nil
      self.registerAssociations(force: false) {}
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "close":
        self.controller?.view.window?.performClose(nil)
        result(nil)
      case "quit":
        result(nil)
        NSApp.terminate(nil)
      case "associations":
        // An explicit settings query also repairs a removed LaunchServices
        // record. Normal launches only request a non-forced background update.
        self.registerAssociations(force: true) {
        let extensions = call.arguments as? [String] ?? []
        let identifier = Bundle.main.bundleIdentifier ?? ""
        var values: [String: [String: Bool]] = [:]
        for ext in extensions {
          guard let type = UTType(filenameExtension: ext) else {
            values[ext] = ["registered": false, "isDefault": false]
            continue
          }
          // A viewer-role handler can differ from Finder's default opener.
          let current = NSWorkspace.shared.urlForApplication(toOpen: type)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
          let handlers = LSCopyAllRoleHandlersForContentType(type.identifier as CFString, .viewer)?.takeRetainedValue() as? [String] ?? []
          values[ext] = ["registered": handlers.contains(identifier), "isDefault": current == identifier]
        }
        result(["mode": "macos", "extensions": values])
        }
      case "setDefaults":
        let extensions = call.arguments as? [String] ?? []
        let documents = Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let declared = Set(documents.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] })
        var identifiers = Set<String>()
        for ext in extensions {
          guard declared.contains(ext), let type = UTType(filenameExtension: ext), !type.isDynamic else {
            result(FlutterError(code: "unsupported_type", message: "Unregistered file type: .\(ext)", details: nil)); return
          }
          identifiers.insert(type.identifier)
        }
        self.registerAssociations(force: true) {
          self.setDefaults(identifiers.sorted()[...], result: result)
        }
      case "share":
        guard let args = call.arguments as? [String: Any], let path = args["path"] as? String,
              FileManager.default.fileExists(atPath: path), let view = self.controller?.view else {
          result(FlutterError(code: "file_missing", message: "The shared file is unavailable", details: nil)); return
        }
        guard self.sharingResult == nil else {
          result(FlutterError(code: "share_busy", message: "A share is already in progress", details: nil)); return
        }
        self.sharingResult = result
        let picker = NSSharingServicePicker(items: [URL(fileURLWithPath: path)])
        self.picker = picker
        picker.delegate = self
        let x = (args["x"] as? Double ?? view.bounds.midX).clamped(to: 0...view.bounds.width)
        let top = (args["y"] as? Double ?? 44).clamped(to: 0...view.bounds.height)
        let y = view.isFlipped ? top : view.bounds.height - top
        picker.show(relativeTo: NSRect(x: x, y: y, width: 1, height: 1), of: view, preferredEdge: .minY)
      case "shareServices":
        guard let path = call.arguments as? String, FileManager.default.fileExists(atPath: path) else {
          result(FlutterError(code: "file_missing", message: "The shared file is unavailable", details: nil)); return
        }
        result(NSSharingService.sharingServices(forItems: [URL(fileURLWithPath: path)]).map { $0.title })
      case "finderOrder":
        guard let path = call.arguments as? String else { result(nil); return }
        self.finderQueue.async {
          let order = Self.finderOrder(path)
          DispatchQueue.main.async { result(order) }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    if let observer = activationObserver { NotificationCenter.default.removeObserver(observer) }
  }

  private func registerAssociations(force: Bool, completion: @escaping () -> Void) {
    let url = Bundle.main.bundleURL
    associationQueue.async {
      NativeStartupTrace.mark("native.associations.begin")
      let status = LSRegisterURL(url as CFURL, force)
      NativeStartupTrace.mark("native.associations.end", data: ["status": status, "forced": force])
      DispatchQueue.main.async(execute: completion)
    }
  }

  private func setDefaults(_ identifiers: ArraySlice<String>, result: @escaping FlutterResult) {
    guard let identifier = identifiers.first else { result(nil); return }
    guard let type = UTType(identifier) else {
      result(FlutterError(code: "unsupported_type", message: "Unregistered file type: \(identifier)", details: nil)); return
    }
    NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { [weak self] error in
      DispatchQueue.main.async {
        if let error = error {
          result(FlutterError(code: "association_failed", message: error.localizedDescription, details: nil))
        } else if let self = self {
          self.setDefaults(identifiers.dropFirst(), result: result)
        } else { result(nil) }
      }
    }
  }

  func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
    if service == nil { finishShare(false) }
  }

  func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
    self
  }

  func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { finishShare(true) }
  func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
    if (error as NSError).code == NSUserCancelledError { finishShare(false); return }
    let result = sharingResult
    sharingResult = nil
    picker = nil
    result?(FlutterError(code: "share_failed", message: error.localizedDescription, details: nil))
  }

  private func finishShare(_ shared: Bool) {
    let result = sharingResult
    sharingResult = nil
    picker = nil
    result?(shared)
  }

  private static func finderOrder(_ path: String) -> [String]? {
    // A handler argument keeps paths out of AppleScript source. Finder's list
    // sort is available, but grouping and manual icon positions are not.
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").isEmpty else { return nil }
    let source = """
    on folderOrder(folderPath)
      set targetFolder to POSIX file folderPath as alias
      tell application "Finder"
        with timeout of 3 seconds
        repeat with w in (get every Finder window)
          try
            if (target of w as alias) is targetFolder and current view of w is list view then
              set options to list view options of w
                set sortColumn to sort column of options
                set sortName to name of sortColumn
                if sortName is name column or sortName is modification date column or sortName is size column then
                  set entries to every item of target of w
                  if sortName is name column then
                    set entries to sort entries by name
                  else if sortName is modification date column then
                    set entries to sort entries by modification date
                  else
                    set entries to sort entries by size
                  end if
                  if sort direction of sortColumn is reversed then set entries to reverse of entries
                  set paths to {}
                  repeat with entry in entries
                    set end of paths to POSIX path of (entry as alias)
                  end repeat
                  return paths
                end if
            end if
          end try
        end repeat
        end timeout
      end tell
      return missing value
    end folderOrder
    """
    guard let script = NSAppleScript(source: source) else { return nil }
    // AppleScript subroutine event: 'ascr'/'psbr', handler name key 'snam'.
    let event = NSAppleEventDescriptor(eventClass: 0x61736372,
                                      eventID: 0x70736272,
                                      targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                      transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(string: "folderOrder"), forKeyword: 0x736e616d)
    let arguments = NSAppleEventDescriptor.list()
    arguments.insert(NSAppleEventDescriptor(string: path), at: 1)
    event.setParam(arguments, forKeyword: AEKeyword(keyDirectObject))
    var error: NSDictionary?
    let output = script.executeAppleEvent(event, error: &error)
    guard error == nil, output.descriptorType == typeAEList else { return nil }
    guard output.numberOfItems > 0 else { return [] }
    return (1...output.numberOfItems).compactMap { output.atIndex($0)?.stringValue }
  }
}

private extension Double {
  func clamped(to range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, self)) }
}
